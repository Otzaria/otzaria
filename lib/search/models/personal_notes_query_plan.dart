import 'package:otzaria/personal_notes/search/personal_notes_search_normalizer.dart';
import 'package:otzaria/personal_notes/search/personal_notes_text_query.dart';
import 'package:otzaria/search/models/search_configuration.dart';
import 'package:otzaria/search/models/search_query_snapshot.dart';
import 'package:otzaria/search/search_query_builder.dart';
import 'package:otzaria/search/utils/user_regex_query.dart';
import 'package:otzaria/utils/text/text_manipulation.dart' as text_utils;
import 'package:otzaria/search/models/search_engine_types.dart';

class PersonalNotesQueryPlan {
  const PersonalNotesQueryPlan({
    this.query,
    this.unsupported = const [],
    this.noteIsSection = false,
  });

  final PersonalNotesTextQuery? query;
  final List<String> unsupported;
  final bool noteIsSection;
}

/// מיפוי האפשרויות האפקטיביות בלבד: שאריות של מצב חיפוש אחר אינן משנות
/// את משמעות השאילתה. אפשרות לא נתמכת מוצגת ככזו, ולא כ״אין תוצאות״.
Future<PersonalNotesQueryPlan> planPersonalNotesQuery(
  SearchQuerySnapshot input,
) async {
  final configuration = input.configuration;
  final mode = configuration.searchMode;
  await PersonalNotesSearchNormalizer.ensureLoaded();
  // זהו אותו מסלול מוקדם של gateway: רג׳קס תקין אינו יורש אפשרויות
  // לקסיקליות (כולל מצב מקורב או שלילה) שנשארו בדיאלוג.
  if (UserRegexQuery.isValid(input.query)) {
    return const PersonalNotesQueryPlan(
      query: PersonalNotesTextQuery(isRegex: true),
    );
  }
  if (mode == SearchMode.fuzzy) {
    return const PersonalNotesQueryPlan(unsupported: ['חיפוש מקורב']);
  }
  final positive = SearchQueryBuilder.normalizeParametersForMode(
    mode,
    customSpacing: input.customSpacing,
    alternativeWords: input.alternativeWords,
    searchOptions: input.searchOptions,
  );
  final advanced = mode == SearchMode.advanced;
  final negative = advanced && input.negativeQuery.trim().isNotEmpty
      ? SearchQueryBuilder.normalizeParametersForMode(
          mode,
          customSpacing: input.negativeCustomSpacing,
          alternativeWords: input.negativeAlternativeWords,
          searchOptions: input.negativeSearchOptions,
        )
      : const SearchModeScopedParameters();
  final unsupported = _unsupportedOptions(
    input,
    positive,
    negative,
    advanced: advanced,
  );
  if (unsupported.isNotEmpty) {
    return PersonalNotesQueryPlan(unsupported: List.unmodifiable(unsupported));
  }
  return _supportedPlan(input, positive, negative, advanced: advanced);
}

/// אפשרויות שהחיפוש בהערות אינו יודע לכבד, ומילים שהמצב השמור אינו תואם להן.
Set<String> _unsupportedOptions(
  SearchQuerySnapshot input,
  SearchModeScopedParameters positive,
  SearchModeScopedParameters negative, {
  required bool advanced,
}) {
  final unsupported = <String>{
    for (final parameters in [positive, negative]) ...[
      for (final options in parameters.searchOptions.values)
        for (final key in options.keys)
          if (!_displayOptions.contains(key)) key,
    ],
  };
  if (!SearchQueryBuilder.restoredPerWordStateMatches(
    input.query,
    spacingValues: positive.customSpacing,
    alternativeWords: positive.alternativeWords,
    searchOptions: positive.searchOptions,
  )) {
    unsupported.add('אפשרויות שאינן תואמות למילות החיפוש');
  }
  if (advanced &&
      input.negativeQuery.trim().isNotEmpty &&
      !SearchQueryBuilder.restoredPerWordStateMatches(
        input.negativeQuery,
        spacingValues: negative.customSpacing,
        alternativeWords: negative.alternativeWords,
        searchOptions: negative.searchOptions,
      )) {
    unsupported.add('אפשרויות שאינן תואמות למילות החיפוש');
  }
  return unsupported;
}

/// התוכנית לשאילתה שכל האפשרויות שלה נתמכות.
PersonalNotesQueryPlan _supportedPlan(
  SearchQuerySnapshot input,
  SearchModeScopedParameters positive,
  SearchModeScopedParameters negative, {
  required bool advanced,
}) {
  final configuration = input.configuration;
  final policy = configuration.matchPolicyWithSpacing(
    positive.customSpacing,
    query: input.query,
  );
  final scope = policy.proximityScope;
  final matching = switch (policy.wordMatchMode) {
    WordMatchMode.anyWord => PersonalNotesWordMatch.any,
    WordMatchMode.mostWords => PersonalNotesWordMatch.most,
    WordMatchMode.atLeast => PersonalNotesWordMatch.atLeast,
    WordMatchMode.all =>
      scope == SearchScope.wordDistance
          ? PersonalNotesWordMatch.window
          : PersonalNotesWordMatch.all,
  };
  final textScope =
      scope == SearchScope.sameParagraph ||
          (scope == SearchScope.wordDistance &&
              policy.wordMatchMode != WordMatchMode.all)
      ? PersonalNotesTextScope.paragraph
      : PersonalNotesTextScope.note;
  return PersonalNotesQueryPlan(
    noteIsSection: scope == SearchScope.sameSection,
    query: PersonalNotesTextQuery(
      policy: PersonalNotesTextPolicy(
        mode: matching,
        scope: textScope,
        distance: configuration.distance,
        anyOrder: policy.anyOrder,
        minimumWords: policy.wordMatchCount,
        customSpacing: positive.customSpacing,
        alternativeWords: text_utils.withHolyNameAlternatives(
          input.query,
          positive.alternativeWords,
        ),
        searchOptions: positive.searchOptions,
      ),
      negativeText: advanced ? input.negativeQuery : '',
      negativePolicy: PersonalNotesTextPolicy(
        mode: scope == SearchScope.wordDistance
            ? PersonalNotesWordMatch.window
            : PersonalNotesWordMatch.all,
        scope: scope == SearchScope.sameParagraph
            ? PersonalNotesTextScope.paragraph
            : PersonalNotesTextScope.note,
        distance: configuration.distance,
        anyOrder: policy.anyOrder,
        customSpacing: negative.customSpacing,
        alternativeWords: text_utils.withHolyNameAlternatives(
          input.negativeQuery,
          negative.alternativeWords,
        ),
        searchOptions: negative.searchOptions,
      ),
    ),
  );
}

// אלו משתמשים בענפי המורפולוגיה המשותפים של המנוע, בלי מילון אינדקס.
// typo/תרגום/ר״ת דורשים API של SearchEngine; התאמת ניקוד דורשת שדה
// מנוקד שה-display matcher אינו בודק. אין להפוך אותם בשקט לחיפוש רגיל.
const _displayOptions = {
  'קידומות דקדוקיות',
  'סיומות דקדוקיות',
  'קידומות',
  'סיומות',
  'כתיב מלא/חסר',
  'חלק ממילה',
  'קידומות ארמיות',
  'סיומות ארמיות',
  'התעלם מגרשיים',
};
