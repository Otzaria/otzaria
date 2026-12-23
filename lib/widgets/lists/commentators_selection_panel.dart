import 'dart:async';

import 'package:otzaria/widgets/misc/app_menu_exports.dart';
import 'package:otzaria/settings/l10n/settings_text.dart';
import 'package:otzaria/book_common/utils/commentator_group_builder.dart';
import 'package:otzaria/book_common/utils/commentator_search_index.dart';
import 'package:otzaria/data/cache/acronyms_cache.dart';
import 'package:otzaria/data/data_providers/sqlite_data_provider.dart';
import 'package:otzaria/book_common/models/book_sort_order.dart';
import 'package:flutter/foundation.dart' show listEquals, setEquals;
import 'package:flutter/material.dart';
import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:otzaria_icons/otzaria_icons.dart';
import 'package:otzaria/widgets/feedback/otzaria_empty_state.dart';
import 'package:otzaria/theme/app_tokens.dart';
import 'package:otzaria/book_common/models/commentator_group.dart';
import 'package:otzaria/book_common/utils/category_settings_utils.dart';
import 'package:otzaria/utils/text/text_manipulation.dart';
import 'package:otzaria/widgets/dialogs/category_commentators_dialog.dart';
import 'package:otzaria/widgets/lists/filter_chips_widget.dart';
import 'package:otzaria/widgets/lists/nav_tree_tile.dart';
import 'package:otzaria/widgets/navigation/nav_panel_search.dart';

@visibleForTesting
const Key commentatorEraChipsGroupKey = Key('commentator_era_chips_group');

@visibleForTesting
const Key commentatorTypeChipsGroupKey = Key('commentator_type_chips_group');

@visibleForTesting
const Key commentatorChipAxesDividerKey = Key('commentator_chip_axes_divider');

class CommentatorsSelectionPanel extends StatefulWidget {
  final List<CommentatorGroup> groups;
  final List<String> selectedCommentators;
  final ValueChanged<List<String>> onSelectionChanged;
  final String bookTitle;
  final BookSortOrder sortOrder;
  final ValueChanged<BookSortOrder>? onSortOrderChanged;

  /// מפרשים "נדירים" שמוסתרים מהרשימה, אלא אם הם ב-[lineRelevantCommentators].
  final Set<String> rareCommentators;

  /// מפרשים נדירים שכן יוצגו כי השורה הנוכחית כוללת קישור מהם.
  final Set<String> lineRelevantCommentators;

  /// מפתחות צ׳יפי הסינון לפי *סוג* הקישור, המוצגים משמאל לצ׳יפי הדורות.
  /// ריק = ציר הסוגים אינו מוצג כלל.
  final List<String> typeChipKeys;

  final Set<String> selectedTypeChips;

  final ValueChanged<Set<String>>? onTypeChipsChanged;

  /// תווית להצגה עבור מפתח סוג. ברירת המחדל: המפתח עצמו.
  final String Function(String key)? typeChipLabelBuilder;

  /// שמות המפרשים שיש להם קישור מכל סוג. בחירת צ׳יפ סוג מצמצמת את רשימת
  /// המפרשים לאלה בלבד, בדיוק כפי שצ׳יפ דור מצמצם אותה. ריק = אין צמצום.
  final Map<String, Set<String>> commentatorsByType;

  /// שרשרת הקטגוריות של הספר. כשיש קטגוריות, מוצג כפתור "קבע כמפרשים
  /// קבועים לקטגוריה" בכותרת הרשימה (issue #866).
  final String? heCategories;

  /// נקרא אחרי קביעת מפרשים לקטגוריה — לניקוי הבחירה הפר-ספרית הנוכחית.
  final VoidCallback? onCategoryDefaultsSaved;

  /// "עבור למפרש": גלילת חלונית המפרשים אל מפרש מסומן (#8126, #1172).
  /// null = במסלול הזה אין רשימה לגלול אליה, והכפתור אינו מוצג.
  final ValueChanged<String>? onJumpToCommentator;

  /// מפרשים שיש להם קטע בפסקה הנוכחית; לשאר הכפתור מושבת עם הסבר.
  final Set<String> jumpTargets;

  /// כשאינו null, כל כפתורי המעבר מושבתים וזה ההסבר (למשל: לא נבחרה פסקה).
  final String? jumpUnavailableReason;

  const CommentatorsSelectionPanel({
    super.key,
    required this.groups,
    required this.selectedCommentators,
    required this.onSelectionChanged,
    required this.bookTitle,
    this.sortOrder = BookSortOrder.catalog,
    this.onSortOrderChanged,
    this.rareCommentators = const {},
    this.lineRelevantCommentators = const {},
    this.typeChipKeys = const [],
    this.selectedTypeChips = const {},
    this.onTypeChipsChanged,
    this.typeChipLabelBuilder,
    this.commentatorsByType = const {},
    this.heCategories,
    this.onCategoryDefaultsSaved,
    this.onJumpToCommentator,
    this.jumpTargets = const {},
    this.jumpUnavailableReason,
  });

  @override
  State<CommentatorsSelectionPanel> createState() =>
      _CommentatorsSelectionPanelState();
}

class _CommentatorsSelectionPanelState
    extends State<CommentatorsSelectionPanel> {
  static const String _torahShebichtavTitle = '__TITLE_TORAH_SHEBICHTAV__';
  static const String _chazalTitle = '__TITLE_CHAZAL__';
  static const String _geonimTitle = '__TITLE_GEONIM__';
  static const String _rishonimTitle = '__TITLE_RISHONIM__';
  static const String _acharonimTitle = '__TITLE_ACHARONIM__';
  static const String _modernTitle = '__TITLE_MODERN__';
  static const String _ungroupedTitle = '__TITLE_UNGROUPED__';
  static const String _torahShebichtavButton = '__BUTTON_TORAH_SHEBICHTAV__';
  static const String _chazalButton = '__BUTTON_CHAZAL__';
  static const String _geonimButton = '__BUTTON_GEONIM__';
  static const String _rishonimButton = '__BUTTON_RISHONIM__';
  static const String _acharonimButton = '__BUTTON_ACHARONIM__';
  static const String _modernButton = '__BUTTON_MODERN__';
  static const String _ungroupedButton = '__BUTTON_UNGROUPED__';

  final TextEditingController _searchController = TextEditingController();
  List<String> _selectedTopics = [];
  List<String> _commentatorsList = [];
  List<String> _torahShebichtav = [];
  List<String> _chazal = [];
  List<String> _geonim = [];
  List<String> _rishonim = [];
  List<String> _acharonim = [];
  List<String> _modern = [];
  List<String> _ungrouped = [];
  int _updateGeneration = 0;

  /// הסינון הראשון הסתיים; לפניו רשימה ריקה אינה אומרת שאין מה להציג.
  bool _listReady = false;
  CommentatorSearchIndex? _searchIndex;
  bool _listeningForSearchAliases = false;

  @override
  void initState() {
    super.initState();
    _update();
  }

  @override
  void didUpdateWidget(CommentatorsSelectionPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    final groupsChanged = !listEquals(oldWidget.groups, widget.groups);
    if (groupsChanged) {
      _searchIndex = null;
      _warmSearchAliases();
    }
    if (groupsChanged ||
        oldWidget.sortOrder != widget.sortOrder ||
        oldWidget.bookTitle != widget.bookTitle ||
        !setEquals(oldWidget.rareCommentators, widget.rareCommentators) ||
        !setEquals(
          oldWidget.lineRelevantCommentators,
          widget.lineRelevantCommentators,
        ) ||
        !setEquals(oldWidget.selectedTypeChips, widget.selectedTypeChips) ||
        !_sameCommentatorsByType(
          oldWidget.commentatorsByType,
          widget.commentatorsByType,
        )) {
      _update();
    }
  }

  /// השוואה עמוקה. `mapEquals` היה משווה את ה-Set-ים בזהות, ומאחר שהמפה
  /// נבנית מחדש בכל build הוא תמיד החזיר false ו-_update רץ בכל rebuild.
  bool _sameCommentatorsByType(
    Map<String, Set<String>> a,
    Map<String, Set<String>> b,
  ) {
    if (identical(a, b)) return true;
    if (a.length != b.length) return false;
    for (final entry in a.entries) {
      final other = b[entry.key];
      if (other == null || !setEquals(entry.value, other)) return false;
    }
    return true;
  }

  /// מפרש נדיר מוסתר מהרשימה אלא אם השורה הנוכחית כוללת קישור מהם.
  bool _isCommentatorVisible(String title) {
    if (!widget.rareCommentators.contains(title)) return true;
    return widget.lineRelevantCommentators.contains(title);
  }

  @override
  void dispose() {
    _listenForSearchAliases(false);
    _searchController.dispose();
    super.dispose();
  }

  /// שמות המפרשים המותרים לפי צ׳יפי הסוג שנבחרו. null = אין סינון סוג.
  Set<String>? _titlesAllowedByType() {
    if (widget.selectedTypeChips.isEmpty || widget.commentatorsByType.isEmpty) {
      return null;
    }
    final allowed = <String>{};
    for (final type in widget.selectedTypeChips) {
      allowed.addAll(widget.commentatorsByType[type] ?? const {});
    }
    return allowed;
  }

  void _listenForSearchAliases(bool active) {
    if (_listeningForSearchAliases == active) return;
    _listeningForSearchAliases = active;
    final aliases = AcronymsCache.instance.revisionChanges;
    final repository = SqliteDataProvider.instance.repositoryChanges;
    if (active) {
      aliases.addListener(_onAliasRevisionChanged);
      repository.addListener(_warmSearchAliases);
    } else {
      aliases.removeListener(_onAliasRevisionChanged);
      repository.removeListener(_warmSearchAliases);
      _searchIndex = null;
    }
  }

  void _onSearchChanged(String text) {
    _listenForSearchAliases(text.trim().isNotEmpty);
    _update();
    _warmSearchAliases();
  }

  void _onAliasRevisionChanged() {
    _searchIndex = null;
    _update();
    scheduleMicrotask(_warmSearchAliases);
  }

  void _warmSearchAliases() {
    if (!_listeningForSearchAliases) return;
    final acronyms = AcronymsCache.instance;
    unawaited(acronyms.warmUp());
    if (widget.groups.any(
      (group) => group.targetsByTitle.values.any(
        (targets) => targets.any((target) => target.source.isAttached),
      ),
    )) {
      unawaited(acronyms.warmUpAttachedWhenReady());
    }
  }

  /// המפרשים התואמים לטקסט החיפוש; null כשאין סינון. האינדקס נבנה בהקלדה
  /// הראשונה ונשמר עד שהקבוצות או הכינויים מתחלפים.
  Set<String>? _titlesMatchingSearch() {
    final text = _searchController.text;
    if (text.trim().isEmpty) return null;
    final index = _searchIndex ??= CommentatorSearchIndex.forGroups(
      widget.groups,
      acronyms: AcronymsCache.instance,
    );
    return index.match(text);
  }

  Future<List<String>> _filterGroup(
    List<CommentatorGroup> groups,
    String groupTitle,
    Set<String>? matchingSearch,
  ) async {
    final group = CommentatorGroup.groupByTitle(groups, groupTitle);
    final allowedByType = _titlesAllowedByType();
    final filteredByQuery = group.commentators
        .where(_isCommentatorVisible)
        .where((title) => allowedByType?.contains(title) ?? true)
        .where((title) => matchingSearch?.contains(title) ?? true);

    if (_selectedTopics.isEmpty) {
      return filteredByQuery.toList();
    }

    final filtered = <String>[];
    for (final title in filteredByQuery) {
      for (final topic in _selectedTopics) {
        // הקבוצה כבר סווגה לפי מקור הספר, כולל הצמדת הערות לספר הבסיס.
        if (topic == 'גאונים'
            ? groupTitle == topic
            : await hasTopic(title, topic)) {
          filtered.add(title);
          break;
        }
      }
    }

    return filtered;
  }

  Future<void> _update() async {
    final generation = ++_updateGeneration;
    final groups = orderCommentatorGroups(widget.groups, widget.sortOrder);
    final matching = _titlesMatchingSearch();
    final torahShebichtav = await _filterGroup(groups, 'תורה שבכתב', matching);
    final chazal = await _filterGroup(groups, 'חז"ל', matching);
    final geonim = await _filterGroup(groups, 'גאונים', matching);
    final rishonim = await _filterGroup(groups, 'ראשונים', matching);
    final acharonim = await _filterGroup(groups, 'אחרונים', matching);
    final modern = await _filterGroup(groups, 'מחברי זמננו', matching);
    final ungrouped = await _filterGroup(groups, 'שאר מפרשים', matching);

    final merged = <String>[];

    if (torahShebichtav.isNotEmpty) {
      merged.add(_torahShebichtavTitle);
      merged.add(_torahShebichtavButton);
      merged.addAll(torahShebichtav);
    }
    if (chazal.isNotEmpty) {
      merged.add(_chazalTitle);
      merged.add(_chazalButton);
      merged.addAll(chazal);
    }
    if (geonim.isNotEmpty) {
      merged.add(_geonimTitle);
      merged.add(_geonimButton);
      merged.addAll(geonim);
    }
    if (rishonim.isNotEmpty) {
      merged.add(_rishonimTitle);
      merged.add(_rishonimButton);
      merged.addAll(rishonim);
    }
    if (acharonim.isNotEmpty) {
      merged.add(_acharonimTitle);
      merged.add(_acharonimButton);
      merged.addAll(acharonim);
    }
    if (modern.isNotEmpty) {
      merged.add(_modernTitle);
      merged.add(_modernButton);
      merged.addAll(modern);
    }
    if (ungrouped.isNotEmpty) {
      merged.add(_ungroupedTitle);
      merged.add(_ungroupedButton);
      merged.addAll(ungrouped);
    }

    if (!mounted || generation != _updateGeneration) return;

    setState(() {
      _torahShebichtav = torahShebichtav;
      _chazal = chazal;
      _geonim = geonim;
      _rishonim = rishonim;
      _acharonim = acharonim;
      _modern = modern;
      _ungrouped = ungrouped;
      _commentatorsList = merged;
      _listReady = true;
    });
  }

  void _emitSelection(List<String> commentators) {
    widget.onSelectionChanged(_orderSelection(commentators));
  }

  List<String> _selectionOrder() {
    final displayed = [
      ..._torahShebichtav,
      ..._chazal,
      ..._geonim,
      ..._rishonim,
      ..._acharonim,
      ..._modern,
      ..._ungrouped,
    ];
    if (widget.sortOrder == BookSortOrder.catalog) return displayed;
    // מיון התצוגה אינו משנה את חוזה סדר הבחירה בעת הוספה או הסרה.
    final visible = displayed.toSet();
    return [
      for (final era in const [
        'תורה שבכתב',
        'חז"ל',
        'גאונים',
        'ראשונים',
        'אחרונים',
        'מחברי זמננו',
        'שאר מפרשים',
      ])
        ...CommentatorGroup.groupByTitle(
          widget.groups,
          era,
        ).commentators.where(visible.contains),
    ];
  }

  List<String> _orderSelection(List<String> commentators) {
    final unique = commentators.toSet();
    final ordered = <String>[];
    final order = _selectionOrder();

    for (final commentator in order) {
      if (unique.remove(commentator)) {
        ordered.add(commentator);
      }
    }

    if (unique.isNotEmpty) {
      ordered.addAll(unique);
    }

    return ordered;
  }

  void _toggleSingleCommentator(String commentator, bool selected) {
    if (selected) {
      _emitSelection([...widget.selectedCommentators, commentator]);
      return;
    }

    _emitSelection(
      widget.selectedCommentators.where((item) => item != commentator).toList(),
    );
  }

  void _toggleGroup(List<String> group, bool selected) {
    final current = List<String>.from(widget.selectedCommentators);
    if (selected) {
      for (final commentator in group) {
        if (!current.contains(commentator)) {
          current.add(commentator);
        }
      }
      _emitSelection(current);
      return;
    }

    current.removeWhere(group.contains);
    _emitSelection(current);
  }

  void _toggleAllVisible(bool selected) {
    final items = _visibleCommentators.toList();

    if (selected) {
      _emitSelection({...widget.selectedCommentators, ...items}.toList());
      return;
    }

    _emitSelection(
      widget.selectedCommentators
          .where((item) => !items.contains(item))
          .toList(),
    );
  }

  String _titleTextForToken(String item) {
    switch (item) {
      case _torahShebichtavTitle:
        return 'תורה שבכתב';
      case _chazalTitle:
        return 'חז"ל';
      case _geonimTitle:
        return 'גאונים';
      case _rishonimTitle:
        return 'ראשונים';
      case _acharonimTitle:
        return 'אחרונים';
      case _modernTitle:
        return 'מחברי זמננו';
      case _ungroupedTitle:
        return 'שאר מפרשים';
      default:
        return '';
    }
  }

  /// צ׳יפי הדורות ("תורה שבכתב", "ראשונים"...) ו"על <הספר>" — ציר הסינון
  /// שמימין. מוצג רק דור שיש לו מפרשים בפועל.
  List<String> _eraChipItems() => [
    if (CommentatorGroup.groupByTitle(
      widget.groups,
      'תורה שבכתב',
    ).commentators.isNotEmpty)
      'תורה שבכתב',
    if (CommentatorGroup.groupByTitle(
      widget.groups,
      'חז"ל',
    ).commentators.isNotEmpty)
      'חז"ל',
    if (CommentatorGroup.groupByTitle(
      widget.groups,
      'גאונים',
    ).commentators.isNotEmpty)
      'גאונים',
    if (CommentatorGroup.groupByTitle(
      widget.groups,
      'ראשונים',
    ).commentators.isNotEmpty)
      'ראשונים',
    if (CommentatorGroup.groupByTitle(
      widget.groups,
      'אחרונים',
    ).commentators.isNotEmpty)
      'אחרונים',
    if (CommentatorGroup.groupByTitle(
      widget.groups,
      'מחברי זמננו',
    ).commentators.isNotEmpty)
      'מחברי זמננו',
    'על ${widget.bookTitle}',
  ];

  /// שורת הצ׳יפים: דורות מימין, סוגי קישור משמאל — שני צירי סינון נפרדים,
  /// בעיצוב זהה לשורת הצ׳יפים בפאנל הקישורים.
  Widget _buildChipsRow(BuildContext context) {
    final types = widget.typeChipKeys;
    final typeLabel = widget.typeChipLabelBuilder ?? (String key) => key;
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        AppTokens.spaceSM,
        AppTokens.spaceXS,
        AppTokens.spaceSM,
        AppTokens.spaceXS,
      ),
      // IntrinsicHeight נותן לקו המפריד גובה גם כשציר אחד גולש לשתי שורות
      child: IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Expanded ולא Flexible: חצי-חצי קבוע, כדי שהקו המפריד יישאר
            // במרכז ולא ינוע לפי רוחב התוכן של כל ציר.
            Expanded(
              child: compactFilterChips(
                key: commentatorEraChipsGroupKey,
                items: _eraChipItems(),
                selected: _selectedTopics,
                labelBuilder: (item) => item,
                onSelectionChanged: (list) {
                  _selectedTopics = list;
                  _update();
                },
              ),
            ),
            if (types.isNotEmpty) ...[
              const VerticalDivider(
                key: commentatorChipAxesDividerKey,
                // width הוא הרוחב הכולל והקו מצויר במרכזו — כך נוצר ריווח
                // משני צדיו וצ׳יפ בקצה הציר אינו נצמד אליו.
                width: AppTokens.spaceSM * 2 + 1,
                thickness: 1,
                indent: AppTokens.spaceXS,
                endIndent: AppTokens.spaceXS,
              ),
              Expanded(
                child: compactFilterChips(
                  key: commentatorTypeChipsGroupKey,
                  items: types,
                  selected: widget.selectedTypeChips.toList(),
                  labelBuilder: typeLabel,
                  onSelectionChanged: (list) =>
                      widget.onTypeChipsChanged?.call(list.toSet()),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  /// חיפוש, צ׳יפ דור או צ׳יפ סוג מצמצמים את הרשימה.
  bool get _isFiltered =>
      _searchController.text.trim().isNotEmpty ||
      _selectedTopics.isNotEmpty ||
      _titlesAllowedByType() != null;

  Iterable<String> get _visibleCommentators => _commentatorsList.where(
    (item) => !item.startsWith('__TITLE_') && !item.startsWith('__BUTTON_'),
  );

  /// האם כל המפרשים המוצגים כרגע מסומנים.
  bool get _allVisibleSelected {
    var hasVisible = false;
    for (final commentator in _visibleCommentators) {
      hasVisible = true;
      if (!widget.selectedCommentators.contains(commentator)) return false;
    }
    return hasVisible;
  }

  /// האם כל מפרשי הספר מסומנים, בלי קשר לסינון — מפרש נדיר שמוסתר
  /// מהרשימה אינו נדרש, כמו ב"הצג את כל המפרשים".
  bool get _allSelected {
    final all = widget.groups
        .expand((group) => group.commentators)
        .where((title) => !widget.rareCommentators.contains(title));
    return all.isNotEmpty && all.every(widget.selectedCommentators.contains);
  }

  /// תיבת סימון קומפקטית לשורת מפרש — ה-trailing של שורת עץ הניווט.
  Widget _selectionCheckbox({
    required bool value,
    required ValueChanged<bool> onChanged,
  }) {
    return Checkbox(
      value: value,
      visualDensity: VisualDensity.compact,
      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
      onChanged: (checked) => onChanged(checked ?? false),
    );
  }

  /// כפתור "עבור למפרש" ליד מפרש מסומן; הסימון עצמו נשאר בתיבה.
  Widget _jumpButton(String title, ValueChanged<String> onJump) {
    final reason = widget.jumpUnavailableReason;
    final enabled = reason == null && widget.jumpTargets.contains(title);
    return IconButton(
      tooltip: enabled ? 'עבור ל$title' : reason ?? 'אין ל$title קטע בפסקה זו',
      icon: const Icon(
        FluentIcons.arrow_enter_left_24_regular,
        size: AppTokens.iconSM,
      ),
      visualDensity: VisualDensity.compact,
      padding: EdgeInsets.zero,
      constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
      onPressed: enabled ? () => onJump(title) : null,
    );
  }

  /// כפתור "קבע כמפרשים קבועים לקטגוריה" — מוצג רק כשלספר יש קטגוריות.
  Widget? _buildCategoryDefaultsButton(BuildContext context) {
    if (parseBookCategories(widget.heCategories).isEmpty) return null;
    return IconButton(
      tooltip: 'קבע כמפרשים קבועים לקטגוריה',
      icon: const Icon(FluentIcons.save_24_regular, size: AppTokens.iconSM),
      visualDensity: VisualDensity.compact,
      padding: EdgeInsets.zero,
      constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
      onPressed: () => showCategoryCommentatorsDialog(
        context: context,
        bookTitle: widget.bookTitle,
        heCategories: widget.heCategories,
        selectedCommentators: widget.selectedCommentators,
        allCommentators: _allSelected,
        onSaved: widget.onCategoryDefaultsSaved,
      ),
    );
  }

  /// מזהה שורת "הצג את כל ..." ומחזיר את התווית והקבוצה שלה.
  ({String label, List<String> commentators})? _groupForButtonToken(
    String item,
  ) {
    switch (item) {
      case _torahShebichtavButton:
        return (label: 'הצג את כל התורה שבכתב', commentators: _torahShebichtav);
      case _chazalButton:
        return (label: 'הצג את כל חז"ל', commentators: _chazal);
      case _geonimButton:
        return (label: 'הצג את כל הגאונים', commentators: _geonim);
      case _rishonimButton:
        return (label: 'הצג את כל הראשונים', commentators: _rishonim);
      case _acharonimButton:
        return (label: 'הצג את כל האחרונים', commentators: _acharonim);
      case _modernButton:
        return (label: 'הצג את כל מחברי זמננו', commentators: _modern);
      case _ungroupedButton:
        return (label: 'הצג את כל שאר המפרשים', commentators: _ungrouped);
      default:
        return null;
    }
  }

  @override
  Widget build(BuildContext context) {
    if (widget.groups.every((group) => group.commentators.isEmpty)) {
      return const OtzariaEmptyState(
        isCompact: true,
        icon: OtzariaIcons.links_24_regular,
        title: 'אין מפרשים',
      );
    }

    final delegate = NavPanelSearchDelegate(
      controller: _searchController,
      hintText: 'סינון מפרשים...',
      onChanged: _onSearchChanged,
      onClear: () => _onSearchChanged(''),
    );
    final hasVisibleCommentators = _commentatorsList.isNotEmpty;
    final isListEmpty = _listReady && !hasVisibleCommentators;
    final leadingItemCount = hasVisibleCommentators || isListEmpty ? 2 : 1;

    return Column(
      children: [
        _buildChipsRow(context),
        Expanded(
          child: NavPanelCollapsibleSearch(
            delegate: delegate,
            child: NavTreeFocusGroup(
              child: ListView.builder(
                padding: kNavTreeListPadding,
                // הכותרת תמיד נגללת; "הצג את כל" או מצב ריק נוסף כשיש צורך.
                itemCount: _commentatorsList.length + leadingItemCount,
                itemBuilder: (context, listIndex) {
                  if (listIndex == 0) {
                    return NavTreeHeader(
                      title: 'מפרשים על ${widget.bookTitle}',
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (widget.onSortOrderChanged != null)
                            AppPopupMenuButton<BookSortOrder>(
                              iconData: FluentIcons.arrow_sort_24_regular,
                              tooltip: context.settingsText(
                                'מיון ספרים ומפרשים',
                              ),
                              initialValue: widget.sortOrder,
                              highlighted:
                                  widget.sortOrder != BookSortOrder.catalog,
                              entries: [
                                for (final order in BookSortOrder.values)
                                  AppMenuEntry(
                                    value: order,
                                    label: context.settingsText(order.label),
                                  ),
                              ],
                              onSelected: widget.onSortOrderChanged!,
                            ),
                          const NavPanelSearchToggle(),
                          ?_buildCategoryDefaultsButton(context),
                        ],
                      ),
                    );
                  }
                  if (isListEmpty && listIndex == 1) {
                    return Padding(
                      padding: const EdgeInsets.only(top: 24.0),
                      child: _isFiltered
                          ? const OtzariaEmptyState(
                              isCompact: true,
                              icon: OtzariaIcons.search_in_library_24_regular,
                              title: 'לא נמצאו מפרשים תואמים',
                            )
                          // בלי סינון, רק מפרשים נדירים מוסתרים (#7927).
                          : const OtzariaEmptyState(
                              isCompact: true,
                              icon: OtzariaIcons.links_24_regular,
                              title: 'אין מפרשים לשורה זו',
                            ),
                    );
                  }
                  if (hasVisibleCommentators && listIndex == 1) {
                    final allVisibleSelected = _allVisibleSelected;
                    return NavTreeGroupCard(
                      isGroupStart: true,
                      isGroupEnd: true,
                      child: NavTreeTile.category(
                        title: 'הצג את כל המפרשים',
                        level: 0,
                        isSelected: allVisibleSelected,
                        trailing: _selectionCheckbox(
                          value: allVisibleSelected,
                          onChanged: _toggleAllVisible,
                        ),
                        onTap: () => _toggleAllVisible(!allVisibleSelected),
                      ),
                    );
                  }
                  final index = listIndex - leadingItemCount;
                  final item = _commentatorsList[index];

                  // כותרת דור — יושבת על רקע החלונית, מחוץ לכרטיס הקבוצה.
                  if (item.startsWith('__TITLE_')) {
                    return NavTreeHeader(title: _titleTextForToken(item));
                  }

                  final groupToken = _groupForButtonToken(item);
                  final isGroupStart =
                      index == 0 ||
                      _commentatorsList[index - 1].startsWith('__TITLE_');
                  final isGroupEnd =
                      index == _commentatorsList.length - 1 ||
                      _commentatorsList[index + 1].startsWith('__TITLE_');

                  if (groupToken != null) {
                    final selected = groupToken.commentators.every(
                      widget.selectedCommentators.contains,
                    );
                    return NavTreeGroupCard(
                      isGroupStart: isGroupStart,
                      isGroupEnd: isGroupEnd,
                      child: NavTreeTile.category(
                        title: groupToken.label,
                        level: 0,
                        isSelected: selected,
                        trailing: _selectionCheckbox(
                          value: selected,
                          onChanged: (checked) => _toggleGroup(
                            groupToken.commentators,
                            checked,
                          ),
                        ),
                        onTap: () => _toggleGroup(
                          groupToken.commentators,
                          !selected,
                        ),
                      ),
                    );
                  }

                  final selected = widget.selectedCommentators.contains(
                    item,
                  );
                  final checkbox = _selectionCheckbox(
                    value: selected,
                    onChanged: (checked) =>
                        _toggleSingleCommentator(item, checked),
                  );
                  final onJump = widget.onJumpToCommentator;
                  return NavTreeGroupCard(
                    isGroupStart: isGroupStart,
                    isGroupEnd: isGroupEnd,
                    child: NavTreeTile.book(
                      title: item,
                      level: 0,
                      isSelected: selected,
                      trailing: selected && onJump != null
                          ? Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [_jumpButton(item, onJump), checkbox],
                            )
                          : checkbox,
                      onTap: () => _toggleSingleCommentator(item, !selected),
                    ),
                  );
                },
              ),
            ),
          ),
        ),
      ],
    );
  }
}
