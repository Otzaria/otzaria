part of 'book_preview_panel.dart';

/// גודל הסמל במצב הריק: רוב הרוחב הפנוי, אך לא יותר ממחצית הגובה — כדי שיישאר
/// מקום לכיתוב גם בחלונית נמוכה.
@visibleForTesting
double emptyPreviewIconSize(BoxConstraints constraints) {
  final byHeight = constraints.hasBoundedHeight
      ? constraints.maxHeight / 2
      : double.infinity;
  return min(constraints.maxWidth * 0.6, byHeight).clamp(0.0, 220.0);
}

/// האם פרמטרי החיפוש של התצוגה המקדימה השתנו. ההשוואה עמוקה: המפות נבנות
/// מחדש בכל רינדור, והשוואת זהות הייתה בונה את הטאב מחדש בלי סוף.
@visibleForTesting
bool previewSearchParametersChanged(
  BookPreviewPanel oldWidget,
  BookPreviewPanel newWidget,
) {
  const equality = DeepCollectionEquality();
  return oldWidget.searchText != newWidget.searchText ||
      oldWidget.searchMode != newWidget.searchMode ||
      oldWidget.searchDistance != newWidget.searchDistance ||
      oldWidget.matchPolicy != newWidget.matchPolicy ||
      !equality.equals(oldWidget.searchOptions, newWidget.searchOptions) ||
      !equality.equals(
        oldWidget.alternativeWords,
        newWidget.alternativeWords,
      ) ||
      !equality.equals(oldWidget.spacingValues, newWidget.spacingValues);
}

/// טאב הטקסט שהתצוגה המקדימה מרנדרת. חשוף לבדיקה כדי לנעול את העברת
/// פרמטרי החיפוש — הם קובעים אילו תוצאות מודגשות, ולא רק מה נמצא.
@visibleForTesting
TextBookTab buildPreviewTextTab({
  required TextBook book,
  required int? targetIndex,
  bool continuesToNextLine = false,
  bool markResultLine = true,
  String? searchText,
  Map<String, Map<String, bool>> searchOptions = const {},
  Map<int, List<String>> alternativeWords = const {},
  Map<String, String> spacingValues = const {},
  SearchMode searchMode = SearchMode.exact,
  int searchDistance = 0,
  SearchMatchPolicy matchPolicy = SearchMatchPolicy.standard,
  bool isVisible = true,
  @visibleForTesting TextBookBloc? blocOverride,
}) {
  final hasTarget = targetIndex != null;
  final tab = TextBookTab(
    book: book,
    index: targetIndex ?? 0,
    // התצוגה המקדימה תמיד רציפה.
    showFixedPageView: false,
    searchText: hasTarget ? (searchText ?? '') : '',
    searchOptions: hasTarget ? searchOptions : const {},
    alternativeWords: hasTarget ? alternativeWords : const {},
    spacingValues: hasTarget ? spacingValues : const {},
    searchMode: hasTarget ? searchMode : SearchMode.exact,
    searchDistance: hasTarget ? searchDistance : 0,
    matchPolicy: hasTarget ? matchPolicy : SearchMatchPolicy.standard,
    initialSearchResultLines: hasTarget && markResultLine
        ? searchResultLinesFor(
            targetIndex,
            continuesToNextLine: continuesToNextLine,
          )
        : null,
    openLeftPane: false,
    // ignore: invalid_use_of_visible_for_testing_member
    blocOverride: blocOverride,
  );
  // התצוגה המקדימה טוענת רק סביב המיקום הנראה: חימום היה טוען את כל הספר
  // ומחזיק אותו בזיכרון גם כשהתצוגה מוסתרת. נשלח לפני LoadContent.
  tab.bloc.add(
    SetTabVisibility(
      isVisible || tab.searchText.trim().isEmpty,
      allowBackgroundWarming: false,
    ),
  );
  return tab;
}
