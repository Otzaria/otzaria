import 'package:flutter/widgets.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/search/utils/facet_helper.dart';
import 'package:otzaria/search/utils/scope_tree.dart';
import 'package:otzaria/settings/l10n/settings_l10n_exports.dart';

/// האם [selection] אינה מצמצמת דבר: כל הספרים, בלי תקופה, מחבר או ספרי יסוד.
bool isWholeLibrarySelection(Set<String> selection) =>
    selection.every((facet) => facet == '/');

/// ההיקף שנבחר בשורה אחת: עד שני שמות של ספרים וקטגוריות (מעבר לזה מספרם),
/// ואחריהם ספרי יסוד, תקופות ומחברים.
String searchScopeSummary(
  BuildContext context,
  Set<String> selection, {
  Library? library,
}) {
  final tree = library == null ? null : ScopeTree.cachedFor(library);
  final categories = [
    for (final facet in FacetHelper.categoryFacetsOf(selection))
      if (facet != '/') facet,
  ];
  String? nameOf(String facet) {
    final name = ScopeTree.facetDisplayName(facet, tree: tree);
    if (name != null || library == null) return name;
    return ScopeTree.bookTitleInLibrary(library, facet);
  }

  final names = [
    if (categories.length <= 2)
      for (final facet in categories) ?nameOf(facet),
  ];
  final parts = [
    if (names.length == categories.length)
      ...names
    else if (categories.length == 1)
      context.settingsText('ספר אחד')
    else
      context.settingsText(
        '{count} פריטים',
        args: {'count': categories.length},
      ),
    for (final facet in FacetHelper.dimensionFacetsOf(selection))
      facet == FacetHelper.baseDimensionFacet
          ? context.settingsText('ספרי יסוד')
          : ScopeTree.facetDisplayName(facet) ?? facet,
  ];
  return parts.isEmpty ? context.settingsText('כל הספרים') : parts.join(', ');
}
