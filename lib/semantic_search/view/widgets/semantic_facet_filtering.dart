import 'package:otzaria_icons/otzaria_icons.dart';
import 'package:otzaria/core/messages/common_messages.dart';
import 'package:otzaria/widgets/feedback/otzaria_error_state.dart';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:otzaria/library/bloc/library_bloc.dart';
import 'package:otzaria/data/book_identity.dart';
import 'package:otzaria/library/bloc/library_state.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/search/view/full_text_facet_filtering.dart';
import 'package:otzaria/search/view/search_navigation_tree.dart';
import 'package:otzaria/text_book/utils/toc_section_range.dart';
import 'package:otzaria/widgets/navigation/nav_panel_search.dart';
import 'package:otzaria_search_engine/otzaria_search_engine.dart'
    show BookLineRange;

/// עץ הקטגוריות של החיפוש החכם — אותו עץ של החיפוש הרגיל, עם ספירת
/// התוצאות שמוצגות כעת.
class SemanticFacetFiltering extends StatefulWidget {
  const SemanticFacetFiltering({
    super.key,
    required this.facetCounts,
    required this.selectedFacets,
    this.scopeFacets = const [],
    required this.isLoading,
    required this.hasResults,
    required this.onSetFacet,
    required this.onToggleFacet,
    required this.onClearAll,
    required this.onToggleDimension,
    this.selectedLineRange,
    this.onSelectHeading,
  });

  final Map<String, int> facetCounts;
  final List<String> selectedFacets;
  final List<String> scopeFacets;
  final bool isLoading;
  final bool hasResults;
  final ValueChanged<String> onSetFacet;
  final ValueChanged<String> onToggleFacet;
  final VoidCallback onClearAll;
  final ValueChanged<String> onToggleDimension;

  /// הכותרת שהתוצאות מצומצמות אליה כעת (#2445).
  final BookLineRange? selectedLineRange;

  /// צמצום לכותרת בספר [facet]; `null` — ביטול הצמצום.
  final void Function(String facet, BookLineRange? range)? onSelectHeading;

  @override
  State<SemanticFacetFiltering> createState() => _SemanticFacetFilteringState();
}

class _SemanticFacetFilteringState extends State<SemanticFacetFiltering>
    with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;

  final TextEditingController _filterQuery = TextEditingController();
  final Map<String, bool> _expansionState = {};

  /// תוכן העניינים של ספרים שנבחרו לבדם; `null` — בטעינה.
  final Map<Book, List<TocEntry>?> _tocs = Map.identity();

  List<TocEntry>? _bookHeadings(Book book) {
    if (book is! TextBook) return null;
    if (_tocs.containsKey(book)) return _tocs[book];
    _tocs[book] = null;
    book.tableOfContents.then(
      (toc) {
        if (mounted) setState(() => _tocs[book] = toc);
      },
      onError: (Object _) {
        if (mounted) setState(() => _tocs[book] = const []);
      },
    );
    return null;
  }

  void _selectHeading(Book book, String facet, TocEntry? heading) {
    final toc = _tocs[book];
    final range = heading == null || toc == null
        ? null
        : tocHeadingLineRange(toc, heading);
    widget.onSelectHeading?.call(
      facet,
      range == null
          ? null
          : BookLineRange(
              filePath: BookIdentity.indexedFilePath(book),
              start: range.start,
              end: range.end,
            ),
    );
  }

  @override
  void dispose() {
    _filterQuery.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return NavPanelCollapsibleSearch(
      presentation: NavPanelSearchPresentation.persistent,
      delegate: NavPanelSearchDelegate(
        controller: _filterQuery,
        hintText: 'איתור ספר…',
        onChanged: (_) => setState(() {}),
        onClear: () => setState(_filterQuery.clear),
      ),
      child: BlocBuilder<LibraryBloc, LibraryState>(
        buildWhen: LibraryState.catalogChanged,
        builder: (context, libraryState) {
          if (libraryState.isLoading) {
            return const Center(child: CircularProgressIndicator());
          }
          if (libraryState.error != null) {
            return OtzariaErrorState(
              title: CommonMessages.loadFailed,
              details: libraryState.error,
            );
          }
          final library = libraryState.library;
          if (library == null) {
            return const OtzariaErrorState(
              title: CommonMessages.noLibraryData,
              icon: OtzariaIcons.library_exclamation_24_regular,
            );
          }
          return SearchNavigationTree(
            library: library,
            facetCounts: widget.facetCounts,
            selectedFacets: widget.selectedFacets,
            scopeFacets: widget.scopeFacets,
            expansion: _expansionState,
            filterQuery: _filterQuery.text,
            isLoading: widget.isLoading,
            hasResults: widget.hasResults,
            onSetFacet: widget.onSetFacet,
            onToggleFacet: widget.onToggleFacet,
            onToggleExpand: (path, isExpanded) =>
                setState(() => _expansionState[path] = !isExpanded),
            onClearAll: widget.onClearAll,
            bookHeadings: widget.onSelectHeading == null ? null : _bookHeadings,
            selectedHeadingLine: widget.selectedLineRange?.start,
            onSelectHeading: _selectHeading,
            rootHeaderAction: SearchDimensionFilterButton(
              selectedFacets: widget.selectedFacets,
              onToggle: widget.onToggleDimension,
            ),
          );
        },
      ),
    );
  }
}
