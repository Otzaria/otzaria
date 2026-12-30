import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:otzaria/data/repository/data_repository.dart';
import 'package:otzaria/library/bloc/library_bloc.dart';
import 'package:otzaria/library/bloc/library_event.dart';
import 'package:otzaria/library/bloc/library_state.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/library/models/library_match_filter.dart';
import 'package:otzaria/library/models/library_tree_rows.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/settings/l10n/settings_text.dart';
import 'package:otzaria/theme/theme_exports.dart';
import 'package:otzaria/widgets/controls/app_icon_button.dart';
import 'package:otzaria/widgets/lists/filter_chips_widget.dart';

/// התוצאות המוצגות אחרי הסינון: מדפי הספרייה, הספרים, ואז שאר התיקיות.
typedef LibraryResults = ({
  List<Category> shelves,
  List<Book> books,
  List<Category> folders,
});

LibraryResults displayedLibraryResults(LibraryState state) {
  final books = (state.searchResults ?? const <Book>[])
      .where(state.matchesSearchBook)
      .toList();
  final shelves = <Category>[];
  final folders = <Category>[];
  if (LibraryMatchFilter.showsFolders(state.selectedMatchFilters)) {
    for (final category in state.searchCategoryResults ?? const <Category>[]) {
      if (!state.searchScope.matchesCategory(category) ||
          !_matchesTopics(_categoryTopics(category), state.selectedTopics)) {
        continue;
      }
      // מדף שהשאילתה רק בתוך מילה בשמו ('הפלאה' ל'פלא') אינו קודם לספרים.
      final leads =
          category.isOfficial &&
          bookSearchTitleStartsQueryWords(
            category.title,
            state.searchQuery ?? '',
          );
      (leads ? shelves : folders).add(category);
    }
  }
  return (shelves: shelves, books: books, folders: folders);
}

Iterable<String> _topicsOf(String text) =>
    text.split(',').map((topic) => topic.trim());

/// תיקייה שייכת לקטגוריות שבנתיב שלה ולשמה — כמו `topics` של ספר.
Iterable<String> _categoryTopics(Category category) =>
    libraryCategoryChain(category).map((ancestor) => ancestor.title);

bool _matchesTopics(Iterable<String> topics, List<String>? selected) =>
    selected == null || selected.isEmpty || topics.any(selected.contains);

/// הקטגוריות שמוצעות לסינון, לפי סדר התצוגה.
const _filterTopics = [
  'תנך',
  'מדרש',
  'משנה',
  'תלמוד בבלי',
  'תלמוד ירושלמי',
  'הלכה',
  'משנה תורה',
  'שולחן ערוך',
  'חסידות',
  'קבלה',
  'ספרי מוסר',
  'שות',
  'גאונים',
  'ראשונים',
  'אחרונים',
  'מחברי זמננו',
];

/// הקטגוריות שקיימות בתוצאות, גם באלה שהסינון הנוכחי מסתיר.
List<String> relevantLibraryTopics(Iterable<Book> books) {
  final present = {for (final book in books) ..._topicsOf(book.topics)};
  return _filterTopics.where(present.contains).toList();
}

/// כמה תוצאות יש מכל סוג התאמה, אחרי סינון הקטגוריות והצמצום.
Map<LibraryMatchFilter, int> libraryMatchCounts(LibraryState state) {
  final kinds = state.searchMatchKinds;
  if (kinds == null) return const {};
  final counts = <LibraryMatchFilter, int>{};
  for (final book in state.searchResults ?? const <Book>[]) {
    if (!state.searchScope.matchesBook(book) ||
        !_matchesTopics(_topicsOf(book.topics), state.selectedTopics)) {
      continue;
    }
    final bookKinds = kinds[book] ?? 0;
    for (final filter in LibraryMatchFilter.values) {
      final bit = filter.bookKind?.bit;
      if (bit != null && bookKinds & bit != 0) {
        counts[filter] = (counts[filter] ?? 0) + 1;
      }
    }
  }
  final folders = (state.searchCategoryResults ?? const <Category>[])
      .where(
        (category) =>
            state.searchScope.matchesCategory(category) &&
            _matchesTopics(_categoryTopics(category), state.selectedTopics),
      )
      .length;
  if (folders > 0) counts[LibraryMatchFilter.folders] = folders;
  return counts;
}

/// שורה דקה מעל התוצאות: מספרן, הצמצומים הפעילים, וכפתור שפותח את הסינון.
class LibraryResultFilters extends StatefulWidget {
  const LibraryResultFilters({
    super.key,
    required this.state,
    required this.resultCount,
    required this.onChanged,
  });

  final LibraryState state;
  final int resultCount;

  /// אחרי כל שינוי, להחזרת הפוקוס לשדה החיפוש.
  final VoidCallback onChanged;

  @override
  State<LibraryResultFilters> createState() => _LibraryResultFiltersState();
}

class _LibraryResultFiltersState extends State<LibraryResultFilters> {
  bool _isOpen = false;
  late List<String> _topics = _relevantTopics();
  late Map<LibraryMatchFilter, int> _counts = libraryMatchCounts(widget.state);

  List<String> _relevantTopics() =>
      relevantLibraryTopics(widget.state.searchResults ?? const []);

  @override
  void didUpdateWidget(LibraryResultFilters oldWidget) {
    super.didUpdateWidget(oldWidget);
    final old = oldWidget.state;
    final state = widget.state;
    final sameResults = identical(old.searchResults, state.searchResults);
    if (!sameResults) _topics = _relevantTopics();
    if (!sameResults ||
        !identical(old.selectedTopics, state.selectedTopics) ||
        old.searchScope != state.searchScope) {
      _counts = libraryMatchCounts(state);
    }
  }

  void _add(LibraryEvent event) {
    context.read<LibraryBloc>().add(event);
    widget.onChanged();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final state = widget.state;
    final author = state.authorFilter;
    final scope = state.searchScope;
    final selectedKinds = state.selectedMatchFilters;
    final selectedTopics = state.selectedTopics ?? const <String>[];
    // סינון לפי סוג יחיד לא משנה דבר; צ'יפ שנבחר נשאר כדי שאפשר יהיה לבטלו.
    final showKinds = _counts.length > 1 || selectedKinds.isNotEmpty;
    final showTopics =
        author == null && (_topics.length > 1 || selectedTopics.isNotEmpty);
    final activeCount = selectedKinds.length + selectedTopics.length;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: AppTokens.spaceXS),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  context.settingsText(
                    widget.resultCount == 1 ? 'תוצאה אחת' : '{count} תוצאות',
                    args: {'count': widget.resultCount},
                  ),
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
              if (showKinds || showTopics)
                _FilterToggle(
                  isOpen: _isOpen,
                  activeCount: activeCount,
                  onPressed: () => setState(() => _isOpen = !_isOpen),
                ),
            ],
          ),
          if (author != null || scope.isActive)
            Wrap(
              alignment: WrapAlignment.center,
              spacing: AppTokens.spaceSM,
              runSpacing: AppTokens.spaceXS,
              children: [
                if (author != null)
                  _RemovableChip(
                    label: context.settingsText(
                      'מחבר: {author}',
                      args: {'author': author},
                    ),
                    onRemoved: () => _add(const ShowAuthorBooks(null)),
                  ),
                if (scope.author case final author?)
                  _RemovableChip(
                    label: context.settingsText(
                      'מחבר: {author}',
                      args: {'author': author},
                    ),
                    onRemoved: () => _add(const SelectSearchAuthor(null)),
                  ),
                if (scope.category case final category?)
                  _RemovableChip(
                    label: context.settingsText(
                      'קטגוריה: {category}',
                      args: {'category': category.label},
                    ),
                    onRemoved: () => _add(const SelectSearchCategory(null)),
                  ),
              ],
            ),
          AnimatedSize(
            duration: AppMotion.duration(context, AppTokens.animFast),
            alignment: Alignment.topCenter,
            child: _isOpen && (showKinds || showTopics)
                ? Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (showKinds)
                        _chips<LibraryMatchFilter>(
                          items: [
                            for (final filter in LibraryMatchFilter.values)
                              if (_counts.containsKey(filter) ||
                                  selectedKinds.contains(filter))
                                filter,
                          ],
                          selected: selectedKinds.toList(),
                          label: (filter) =>
                              '${filter.label} (${_counts[filter] ?? 0})',
                          onChanged: (kinds) =>
                              _add(SelectMatchFilters(kinds.toSet())),
                        ),
                      if (showTopics)
                        _chips<String>(
                          items: _topics,
                          selected: selectedTopics,
                          label: (topic) => topic,
                          onChanged: (topics) => _add(SelectTopics(topics)),
                        ),
                    ],
                  )
                : const SizedBox(width: double.infinity),
          ),
        ],
      ),
    );
  }

  Widget _chips<T>({
    required List<T> items,
    required List<T> selected,
    required String Function(T) label,
    required ValueChanged<List<T>> onChanged,
  }) => FilterChipsSelector<T>(
    items: items,
    selectedItems: selected,
    labelBuilder: label,
    onSelectionChanged: onChanged,
    wrapAlignment: WrapAlignment.center,
    wrapSpacing: AppTokens.spaceXS,
    padding: const EdgeInsets.only(bottom: AppTokens.spaceXS),
    chipBuilder: (context, item, isSelected) {
      final theme = Theme.of(context);
      return Chip(
        label: Text(label(item)),
        visualDensity: VisualDensity.compact,
        backgroundColor: isSelected
            ? theme.colorScheme.secondaryContainer
            : null,
        labelStyle: theme.textTheme.labelSmall?.copyWith(
          color: isSelected ? theme.colorScheme.onSecondaryContainer : null,
        ),
        labelPadding: EdgeInsets.zero,
      );
    },
  );
}

class _RemovableChip extends StatelessWidget {
  const _RemovableChip({required this.label, required this.onRemoved});

  final String label;
  final VoidCallback onRemoved;

  @override
  Widget build(BuildContext context) => Tooltip(
    message: label,
    child: Chip(
      label: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
      visualDensity: VisualDensity.compact,
      labelStyle: Theme.of(context).textTheme.labelSmall,
      deleteIcon: const Icon(
        FluentIcons.dismiss_24_regular,
        size: AppTokens.iconXS,
      ),
      deleteButtonTooltipMessage: context.settingsText('נקה סינון'),
      onDeleted: onRemoved,
    ),
  );
}

class _FilterToggle extends StatelessWidget {
  const _FilterToggle({
    required this.isOpen,
    required this.activeCount,
    required this.onPressed,
  });

  final bool isOpen;
  final int activeCount;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => Badge.count(
    count: activeCount,
    isLabelVisible: activeCount > 0,
    child: AppIconButton(
      size: AppIconButtonSize.small,
      icon: const Icon(FluentIcons.filter_24_regular),
      tooltip: context.settingsText('סינון תוצאות'),
      isSelected: isOpen || activeCount > 0,
      onPressed: onPressed,
    ),
  );
}
