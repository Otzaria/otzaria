import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:otzaria_icons/otzaria_icons.dart';
import 'package:otzaria/widgets/navigation/search_result_navigator.dart';
import 'package:otzaria/book_common/utils/commentary_search_utils.dart';
import 'package:otzaria/widgets/commentary/commentary_search_results_list.dart';
import 'package:otzaria/widgets/navigation/search_pane_base.dart';
import 'package:otzaria/shortcuts/find_result_shortcuts.dart';

/// The search tab of a commentators tab, for text and PDF books. The
/// commentary list that runs the search reports its result count, current
/// result and snippets through the notifiers, and moves between results
/// through the callbacks.
class CommentarySearchPane extends StatelessWidget {
  const CommentarySearchPane({
    super.key,
    required this.controller,
    required this.focusNode,
    required this.hintText,
    required this.totalResults,
    required this.currentResult,
    required this.snippets,
    required this.onPrevious,
    required this.onNext,
    required this.onSnippetTap,
  });

  final TextEditingController controller;
  final FocusNode focusNode;
  final String hintText;
  final ValueListenable<int> totalResults;
  final ValueListenable<int> currentResult;
  final ValueListenable<List<CommentarySearchSnippet>> snippets;
  final VoidCallback onPrevious;
  final VoidCallback onNext;
  final ValueChanged<int> onSnippetTap;

  @override
  Widget build(BuildContext context) => FindResultShortcuts(
    onNext: onNext,
    onPrevious: onPrevious,
    child: ValueListenableBuilder<TextEditingValue>(
      valueListenable: controller,
      builder: (context, value, _) {
        final hasQuery = value.text.isNotEmpty;
        return ValueListenableBuilder<int>(
          valueListenable: totalResults,
          builder: (context, total, _) => ValueListenableBuilder<int>(
            valueListenable: currentResult,
            builder: (context, current, _) => SearchPaneBase(
              searchController: controller,
              focusNode: focusNode,
              hintText: hintText,
              icon: OtzariaIcons.search_in_book_24_regular,
              isNoResults: hasQuery && total == 0,
              resetSearchCallback: controller.clear,
              onSubmitted: onNext,
              // -1: שאילתה חדשה שעוד לא נווטה, כך ש-Enter מגיע לתוצאה הראשונה.
              resultCountString: hasQuery && total > 0
                  ? commentarySearchCountText(total, current)
                  : null,
              resultToolbar: hasQuery && total > 0
                  ? SearchResultNavigator(
                      onPrevious: current > 0 ? onPrevious : null,
                      onNext: current < total - 1 ? onNext : null,
                    )
                  : null,
              resultsWidget:
                  ValueListenableBuilder<List<CommentarySearchSnippet>>(
                    valueListenable: snippets,
                    builder: (context, snippets, _) =>
                        CommentarySearchResultsList(
                          query: value.text,
                          snippets: snippets,
                          currentIdx: current,
                          onSnippetTap: onSnippetTap,
                        ),
                  ),
            ),
          ),
        );
      },
    ),
  );
}
