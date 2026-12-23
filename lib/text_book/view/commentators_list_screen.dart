import 'package:otzaria/settings/engine/settings_event.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:flutter/foundation.dart' show listEquals, setEquals;
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:otzaria/models/link_types.dart';
import 'package:otzaria/settings/services/per_book_settings_service.dart';
import 'package:otzaria/text_book/bloc/text_book_bloc.dart';
import 'package:otzaria/text_book/bloc/text_book_event.dart';
import 'package:otzaria/text_book/bloc/text_book_state.dart';
import 'package:otzaria/book_common/utils/category_settings_utils.dart';
import 'package:otzaria/book_common/utils/commentary_type_filter.dart';
import 'package:otzaria/book_common/utils/commentator_group_builder.dart';
import 'package:otzaria/text_book/utils/commentators_context_menu.dart';
import 'package:otzaria/text_book/widgets/text_book_state_builder.dart';
import 'package:otzaria/widgets/lists/commentators_selection_panel.dart';

class CommentatorsListView extends StatefulWidget {
  /// צ׳יפי הסינון לפי סוג מפרש. ריקים = ציר הסוגים אינו מוצג.
  final List<String> typeChipKeys;
  final Set<String> selectedTypeChips;
  final ValueChanged<Set<String>>? onTypeChipsChanged;

  /// "עבור למפרש" (#8126); null = אין כאן רשימת מפרשים לגלול אליה.
  final ValueChanged<String>? onJumpToCommentator;

  /// המפרשים שאפשר לעבור אליהם. null = אלה שיש להם קטע בפסקה הנבחרת, שתחתיה
  /// מוצג כרטיס המפרשים ("מפרשים מתחת").
  final Set<String>? jumpTargets;

  const CommentatorsListView({
    super.key,
    this.typeChipKeys = const [],
    this.selectedTypeChips = const {},
    this.onTypeChipsChanged,
    this.onJumpToCommentator,
    this.jumpTargets,
  });

  @override
  State<CommentatorsListView> createState() => CommentatorsListViewState();
}

class CommentatorsListViewState extends State<CommentatorsListView> {
  WeakReference<TextBookLoaded>? _lineRelevantFor;
  Set<String> _lineRelevant = const {};

  @override
  Widget build(BuildContext context) {
    return TextBookStateBuilder(
      loadingWidget: const Center(),
      buildWhen: _shouldRebuild,
      builder: (context, state) {
        return CommentatorsSelectionPanel(
          sortOrder: context.select(
            (SettingsBloc bloc) => bloc.state.bookSortOrder,
          ),
          onSortOrderChanged: (order) =>
              context.read<SettingsBloc>().add(UpdateBookSortOrder(order)),
          groups: state.commentatorGroups,
          selectedCommentators: state.activeCommentators,
          bookTitle: state.book.title,
          rareCommentators: state.rareCommentators,
          lineRelevantCommentators: _lineRelevantCommentators(state),
          onSelectionChanged: (commentators) {
            context.read<TextBookBloc>().add(UpdateCommentators(commentators));
          },
          typeChipKeys: widget.typeChipKeys,
          selectedTypeChips: widget.selectedTypeChips,
          typeChipLabelBuilder: LinkTypes.hebrewLabel,
          commentatorsByType: CommentaryTypeFilter.commentatorsByType(
            state.links,
          ),
          onTypeChipsChanged: widget.onTypeChipsChanged,
          heCategories: bookCategoriesSource(state.book),
          onCategoryDefaultsSaved: () =>
              TextBookPerBookSettings.clearActiveCommentators(
                state.book,
                expected: state.activeCommentators,
              ),
          onJumpToCommentator: widget.onJumpToCommentator,
          jumpTargets: widget.onJumpToCommentator == null
              ? const {}
              : widget.jumpTargets ?? _belowJumpTargets(state),
          jumpUnavailableReason:
              widget.onJumpToCommentator != null &&
                  widget.jumpTargets == null &&
                  commentatorJumpParagraph(state) == null
              ? 'יש לבחור פסקה כדי לעבור למפרש'
              : null,
        );
      },
    );
  }

  // גלילה בקורא משדרת מצב בכל שורה; הרשימה נבנית מחדש רק כשקלט שלה השתנה.
  bool _shouldRebuild(TextBookState previous, TextBookState current) {
    if (previous is! TextBookLoaded || current is! TextBookLoaded) return true;
    // BlocBuilder מחזיק את המצב שנבנה; פינוי תוכן חייב לשחרר את הגוף הקודם.
    return !identical(previous.content, current.content) ||
        !identical(previous.book, current.book) ||
        !identical(previous.links, current.links) ||
        previous.commentatorGroups != current.commentatorGroups ||
        !listEquals(previous.activeCommentators, current.activeCommentators) ||
        !setEquals(previous.rareCommentators, current.rareCommentators) ||
        (widget.onJumpToCommentator != null &&
            widget.jumpTargets == null &&
            (commentatorJumpParagraph(previous) !=
                    commentatorJumpParagraph(current) ||
                !identical(previous.linksByLine, current.linksByLine) ||
                !identical(previous.bookNotes, current.bookNotes) ||
                !identical(
                  previous.availableCommentators,
                  current.availableCommentators,
                ))) ||
        !setEquals(
          _lineRelevantCommentators(previous),
          _lineRelevantCommentators(current),
        );
  }

  /// המפרשים שבכרטיס שמתחת לפסקה הנבחרת, כמו בתפריט "מפרשים על פסקה זו".
  Set<String> _belowJumpTargets(TextBookLoaded state) {
    final paragraph = commentatorJumpParagraph(state);
    return paragraph == null
        ? const {}
        : commentatorJumpTargetsBelow(state, paragraph);
  }

  /// אינדקסי השורות הנוכחיים (בחירה מרובה אם יש, אחרת הנראות) שלפיהם מחליטים
  /// אילו מפרשים נדירים כן להציג ברשימה.
  Set<String> _lineRelevantCommentators(TextBookLoaded state) {
    if (state.rareCommentators.isEmpty) return const {};
    // ה-build משתמש בסט שכבר חושב עבור אותו מצב ב-buildWhen.
    if (identical(state, _lineRelevantFor?.target)) return _lineRelevant;
    final indexes = state.selectedIndices.isNotEmpty
        ? state.selectedIndices
        : (state.visibleIndices.isNotEmpty
              ? state.visibleIndices
              : (state.selectedIndex != null
                    ? [state.selectedIndex!]
                    : const <int>[]));
    _lineRelevantFor = WeakReference(state);
    return _lineRelevant = lineRelevantRareCommentators(
      rareCommentators: state.rareCommentators,
      currentIndexes: indexes,
      linksByLine: state.linksByLine,
    );
  }
}
