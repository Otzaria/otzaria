import 'package:otzaria/search/models/search_configuration.dart';
import 'package:otzaria/search/models/search_engine_types.dart';

abstract class SearchEvent {
  const SearchEvent();
}

class UpdateFilterQuery extends SearchEvent {
  final String query;
  UpdateFilterQuery(this.query);
}

class ClearFilter extends SearchEvent {
  ClearFilter();
}

/// הרצה מחדש של החיפוש הנוכחי אחרי שינוי הגדרה. שולחים אותו — ולא
/// [UpdateSearchQuery] חשוף — כדי שהאפשרויות המתקדמות (ובראשן "ניקוד",
/// שמעבירה לשדה המנוקד) לא יאבדו ויחזירו תוצאות של שאילתה אחרת.
class RerunSearch extends SearchEvent {
  const RerunSearch();
}

/// עצירת חיפוש איטי שעדיין ממתין לתוצאה ראשונה.
class StopSearch extends SearchEvent {
  const StopSearch();
}

class UpdateSearchQuery extends SearchEvent {
  final String query;
  final String? negativeQuery;
  final Map<String, String>? customSpacing;
  final Map<int, List<String>>? alternativeWords;
  final Map<String, Map<String, bool>>? searchOptions;
  final Map<String, String>? negativeCustomSpacing;
  final Map<int, List<String>>? negativeAlternativeWords;
  final Map<String, Map<String, bool>>? negativeSearchOptions;
  UpdateSearchQuery(
    this.query, {
    this.negativeQuery,
    Map<String, String>? customSpacing,
    Map<int, List<String>>? alternativeWords,
    Map<String, Map<String, bool>>? searchOptions,
    Map<String, String>? negativeCustomSpacing,
    Map<int, List<String>>? negativeAlternativeWords,
    Map<String, Map<String, bool>>? negativeSearchOptions,
  }) : customSpacing = customSpacing == null
           ? null
           : Map.unmodifiable(customSpacing),
       alternativeWords = _freezeAlternatives(alternativeWords),
       searchOptions = _freezeOptions(searchOptions),
       negativeCustomSpacing = negativeCustomSpacing == null
           ? null
           : Map.unmodifiable(negativeCustomSpacing),
       negativeAlternativeWords = _freezeAlternatives(negativeAlternativeWords),
       negativeSearchOptions = _freezeOptions(negativeSearchOptions);

  // הקפאה כבר בעת יצירת האירוע מגינה גם על תור ה-bloc ועל חיפוש חוזר
  // בסינון/דפדוף, לפני שהאירוע הגיע לבניית SearchQuerySnapshot.
  static Map<int, List<String>>? _freezeAlternatives(
    Map<int, List<String>>? values,
  ) => values == null
      ? null
      : Map.unmodifiable({
          for (final entry in values.entries)
            entry.key: List<String>.unmodifiable(entry.value),
        });

  static Map<String, Map<String, bool>>? _freezeOptions(
    Map<String, Map<String, bool>>? values,
  ) => values == null
      ? null
      : Map.unmodifiable({
          for (final entry in values.entries)
            entry.key: Map<String, bool>.unmodifiable(entry.value),
        });
}

class UpdateDistance extends SearchEvent {
  final int distance;
  UpdateDistance(this.distance);
}

class UpdateDistanceWithoutSearch extends SearchEvent {
  final int distance;
  UpdateDistanceWithoutSearch(this.distance);
}

class UpdateProximityScopeWithoutSearch extends SearchEvent {
  final SearchScope scope;
  UpdateProximityScopeWithoutSearch(this.scope);
}

/// עדכון מצב התאמת המילים (כל המילים / מילה אחת / רוב / לפחות X).
/// [count] רלוונטי רק ל-atLeast; null משאיר את הערך הקיים.
class UpdateWordMatchMode extends SearchEvent {
  final WordMatchMode mode;
  final int? count;
  UpdateWordMatchMode(this.mode, {this.count});
}

class UpdateWordMatchModeWithoutSearch extends SearchEvent {
  final WordMatchMode mode;
  final int? count;
  UpdateWordMatchModeWithoutSearch(this.mode, {this.count});
}

/// "שמור על סדר המילים המקורי": [anyOrder] מתיר את מילות השאילתה בכל סדר
/// בתוך חלון המרווח.
class UpdateWordOrder extends SearchEvent {
  final bool anyOrder;
  UpdateWordOrder(this.anyOrder);
}

class UpdateWordOrderWithoutSearch extends SearchEvent {
  final bool anyOrder;
  UpdateWordOrderWithoutSearch(this.anyOrder);
}

class ToggleSearchMode extends SearchEvent {}

class SetSearchMode extends SearchEvent {
  final SearchMode searchMode;
  SetSearchMode(this.searchMode);
}

class SetSearchModeWithoutSearch extends SearchEvent {
  final SearchMode searchMode;
  SetSearchModeWithoutSearch(this.searchMode);
}

/// עדכון בחירות של רכיבי חיפוש סטטיים מתוספים, ללא הרצת חיפוש מקומי.
class UpdatePluginSearchSelectionsWithoutSearch extends SearchEvent {
  final Map<String, bool> selections;
  const UpdatePluginSearchSelectionsWithoutSearch(this.selections);
}

class AddFacet extends SearchEvent {
  final String facet;
  AddFacet(this.facet);
}

class RemoveFacet extends SearchEvent {
  final String facet;
  RemoveFacet(this.facet);
}

class SetFacet extends SearchEvent {
  final String facet;
  final Map<String, String>? customSpacing;
  final Map<int, List<String>>? alternativeWords;
  final Map<String, Map<String, bool>>? searchOptions;
  SetFacet(
    this.facet, {
    this.customSpacing,
    this.alternativeWords,
    this.searchOptions,
  });
}

/// הגדרת מספר facets בבת אחת ללא הפעלת חיפוש
class SetFacetsWithoutSearch extends SearchEvent {
  final List<String> facets;

  /// בחירה מתוך עץ התוצאות: ההיקף נשאר, כדי שהשורש יחזיר אליו.
  final bool keepScope;
  const SetFacetsWithoutSearch(this.facets, {this.keepScope = false});
}

class UpdateSortOrder extends SearchEvent {
  final ResultsOrder order;
  UpdateSortOrder(this.order);
}

/// שינוי מצב איחוד התוצאות (ללא / לפי סעיף / טקסט זהה) — מריץ את החיפוש
/// מחדש, כי הקיבוץ מתבצע במנוע.
class UpdateResultGrouping extends SearchEvent {
  final ResultGroupingMode grouping;
  UpdateResultGrouping(this.grouping);
}

class UpdateNumResults extends SearchEvent {
  final int numResults;
  UpdateNumResults(this.numResults);
}

class ResetSearch extends SearchEvent {}

// Event פנימי לעדכון facet counts
class UpdateFacetCounts extends SearchEvent {
  final Map<String, int> facetCounts;
  UpdateFacetCounts(this.facetCounts);
}

class ReplaceFacetCounts extends SearchEvent {
  final Map<String, int> facetCounts;

  /// מזהה החיפוש שעבורו חושבו הספירות. נבדק שוב בזמן עיבוד ה-event —
  /// הבדיקה לפני ה-add לא מספיקה, כי חיפוש חדש יכול להתחיל בזמן שה-event
  /// ממתין בתור, ואז ספירות ישנות היו דורסות את החדשות.
  final int requestId;

  /// חתימת החיפוש שעבורו חושבו הספירות (ראו SearchBloc._facetRecountSignature).
  final String? signature;

  /// ספירות המנוע לפי ספר שמהן נבנו [facetCounts].
  final Map<String, int>? bookCounts;

  /// טעינת הקטלוג שממנה נבנו [facetCounts].
  final Object? catalog;
  ReplaceFacetCounts(
    this.facetCounts, {
    required this.requestId,
    this.signature,
    this.bookCounts,
    this.catalog,
  });
}

// Event לטעינת תוצאות נוספות
/// אירוע שמבקש עמוד של אותו חיפוש: האפשרויות המתקדמות אינן נשמרות ב-state.
abstract class SearchPageEvent extends SearchEvent {
  final Map<String, String>? customSpacing;
  final Map<int, List<String>>? alternativeWords;
  final Map<String, Map<String, bool>>? searchOptions;
  final Map<String, String>? negativeCustomSpacing;
  final Map<int, List<String>>? negativeAlternativeWords;
  final Map<String, Map<String, bool>>? negativeSearchOptions;
  SearchPageEvent({
    this.customSpacing,
    this.alternativeWords,
    this.searchOptions,
    this.negativeCustomSpacing,
    this.negativeAlternativeWords,
    this.negativeSearchOptions,
  });
}

class LoadMoreResults extends SearchPageEvent {
  LoadMoreResults({
    super.customSpacing,
    super.alternativeWords,
    super.searchOptions,
    super.negativeCustomSpacing,
    super.negativeAlternativeWords,
    super.negativeSearchOptions,
  });
}

/// העמוד שלפני החלון המוצג, אחרי קפיצה לקטגוריה (#7625).
class LoadEarlierResults extends SearchPageEvent {
  LoadEarlierResults({
    super.customSpacing,
    super.alternativeWords,
    super.searchOptions,
    super.negativeCustomSpacing,
    super.negativeAlternativeWords,
    super.negativeSearchOptions,
  });
}

/// לחיצה על קטגוריה בעץ התוצאות: גלילה לתוצאה הראשונה שלה, בלי לשנות את
/// הסינון (#7625). [run] היא ההרצה שבה נלחצה.
class JumpToFacet extends SearchPageEvent {
  final String facet;
  final int run;
  JumpToFacet(
    this.facet, {
    required this.run,
    super.customSpacing,
    super.alternativeWords,
    super.searchOptions,
    super.negativeCustomSpacing,
    super.negativeAlternativeWords,
    super.negativeSearchOptions,
  });
}
