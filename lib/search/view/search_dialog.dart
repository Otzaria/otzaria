import 'dart:async';
import 'dart:math' show max;

import 'package:flutter/foundation.dart';
import 'package:otzaria/search/models/search_engine_types.dart';
import 'package:flutter/material.dart';
import 'package:otzaria/core/windowing/app_window_keys.dart';
import 'package:otzaria/core/windowing/device_chrome.dart';
import 'package:otzaria/bookmarks/models/bookmark.dart';
import 'package:otzaria/bookmarks/models/semantic_search_history.dart';
import 'package:otzaria/theme/app_shadows.dart';
import 'package:otzaria/theme/app_density.dart';
import 'package:otzaria/theme/app_surfaces.dart';
import 'package:otzaria/theme/app_tokens.dart';
import 'package:flutter/services.dart';
import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:otzaria/theme/layout_tokens.dart';
import 'package:otzaria/widgets/controls/toggle_pill.dart';
import 'package:otzaria/widgets/dialogs/app_dialog_frame.dart';
import 'package:otzaria_icons/otzaria_icons.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:otzaria/core/focus_repository.dart';
import 'package:otzaria/data/book_identity.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/core/messages/library_messages.dart';
import 'package:otzaria/core/messages/semantic_search_messages.dart';
import 'package:otzaria/history/bloc/history_bloc.dart';
import 'package:otzaria/history/bloc/history_event.dart';
import 'package:otzaria/history/bloc/history_state.dart';
import 'package:otzaria/search/search_scope_preferences.dart';
import 'package:otzaria/search/view/search_history_menu.dart';
import 'package:otzaria/search/view/search_panel_rows.dart';
import 'package:otzaria/search/view/search_scope_menu.dart';
import 'package:otzaria/search/view/search_word_options.dart';
import 'package:otzaria/indexing/bloc/indexing_bloc.dart';
import 'package:otzaria/indexing/bloc/indexing_event.dart';
import 'package:otzaria/indexing/bloc/indexing_state.dart';
import 'package:otzaria/navigation/side_panels/side_panel_frame.dart';
import 'package:otzaria/navigation/side_panels/side_panels_controller.dart';
import 'package:otzaria/navigation/view/main_window_screen.dart';
import 'package:otzaria/widgets/feedback/otzaria_empty_state.dart';
import 'package:otzaria/search/bloc/search_bloc.dart';
import 'package:otzaria/search/bloc/search_state.dart';
import 'package:otzaria/search/bloc/search_event.dart';
import 'package:otzaria/search/utils/facet_helper.dart';
import 'package:otzaria/search/models/search_configuration.dart';
import 'package:otzaria/search/search_defaults.dart';
import 'package:otzaria/search/search_dialog_query.dart';
import 'package:otzaria/search/search_query_builder.dart';
import 'package:otzaria/search/search_query_words.dart';
import 'package:otzaria/plugins/models/plugin_book_filter.dart';
import 'package:otzaria/plugins/models/plugin_search_dialog_item.dart';
import 'package:otzaria/plugins/services/plugin_page_launcher.dart';
import 'package:otzaria/plugins/services/plugin_search_dialog_registry.dart';
import 'package:otzaria/plugins/services/plugin_search_selection_preferences.dart';
import 'package:otzaria/plugins/services/plugin_usage_tracker.dart';
import 'package:otzaria/search/utils/category_query_parser.dart';
import 'package:otzaria/data/repository/data_repository.dart';
import 'package:otzaria/library/bloc/library_bloc.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/search/view/enhanced_search_field.dart';
import 'package:otzaria/search/view/advanced_search_controls.dart';
import 'package:otzaria/indexing/models/index_update_mode.dart';
import 'package:otzaria/search/view/full_text_settings_widgets.dart';
import 'package:otzaria/settings/l10n/settings_l10n_exports.dart';
import 'package:otzaria/tabs/bloc/tabs_bloc.dart';
import 'package:otzaria/tabs/bloc/tabs_event.dart';
import 'package:otzaria/tabs/models/combined_tab.dart';
import 'package:otzaria/tabs/models/searching_tab.dart';
import 'package:otzaria/widgets/controls/action_buttons.dart';
import 'package:otzaria/widgets/controls/segmented_control.dart';
import 'package:otzaria/widgets/dialogs/app_dialogs.dart';
import 'package:otzaria/widgets/layout/scroll_edge_shadow.dart';
import 'package:otzaria/widgets/misc/keyboard_dialog_navigation.dart';
import 'package:otzaria/widgets/misc/reveal_focus_on_resize.dart';
import 'package:otzaria/widgets/text/otzaria_search_field.dart';
import 'package:otzaria/widgets/text/rtl_text_field.dart';
import 'package:otzaria/navigation/bloc/navigation_bloc.dart';
import 'package:otzaria/navigation/bloc/navigation_event.dart';
import 'package:otzaria/navigation/bloc/navigation_state.dart';
import 'package:otzaria/widgets/feedback/indexing_warning.dart';
import 'package:otzaria/data/data_providers/tantivy_data_provider.dart';
import 'package:otzaria/core/ui_snack.dart';
import 'package:otzaria/tour/tour_target_keys.dart';
import 'package:otzaria/search_feedback/search_feedback_api.dart';
import 'package:otzaria/search_feedback/search_feedback_service.dart';
import 'package:otzaria/search_feedback/semantic_search_strings.dart';
import 'package:otzaria/semantic_search/bloc/semantic_search_bloc.dart';
import 'package:otzaria/semantic_search/models/semantic_availability.dart';
import 'package:otzaria/semantic_search/models/semantic_mode_gate.dart';
import 'package:otzaria/semantic_search/models/semantic_result_item.dart';
import 'package:otzaria/semantic_search/repository/semantic_search_repository.dart';
import 'package:otzaria/semantic_search/view/semantic_mode_panel.dart';
import 'package:otzaria/tabs/models/semantic_search_tab.dart';

typedef PluginSearchSubmitLauncher = void Function(
  String pluginId,
  Map<String, dynamic> payload,
);

/// פותח את דף התוסף עם האירוע `search.requested`.
void launchPluginSearch(
  BuildContext context,
  String pluginId,
  Map<String, dynamic> payload,
) {
  PluginUsageTracker.instance.recordUse(pluginId);
  PluginPageLauncher.instance.open(
    pluginId,
    topic: 'search.requested',
    payload: payload,
    viewId: View.of(context).viewId,
    windowKeys: AppWindowKeys.of(context),
  );
}

class SearchDialogResult {
  const SearchDialogResult({
    required this.query,
    required this.searchOptions,
    required this.alternativeWords,
    required this.spacingValues,
    required this.searchMode,
    required this.distance,
    this.matchPolicy = SearchMatchPolicy.standard,
    this.searchTemplate,
    this.pluginSearchSelections = const {},
  });

  final String query;
  final Map<String, Map<String, bool>> searchOptions;
  final Map<int, List<String>> alternativeWords;
  final Map<String, String> spacingValues;
  final SearchMode searchMode;
  final int distance;

  /// טווח הקרבה ומצב התאמת המילים שנבחרו בדיאלוג — ראו [SearchMatchPolicy].
  final SearchMatchPolicy matchPolicy;
  final InBookSearchTemplate? searchTemplate;

  /// בחירות של שורות החיפוש הסטטיות שהיו פעילות בעת אישור הדיאלוג.
  final Map<String, bool> pluginSearchSelections;
}

/// כל פקדי החיפוש: בספרייה הם תוכן של חלונית צד, ובתוך ספר דיאלוג. בהגשה
/// המשטח נסגר והתוצאות נפתחות בכרטיסייה.
class SearchDialog extends StatefulWidget {
  final SearchingTab? existingTab;

  /// טאב תוצאות חי לעריכה: החיפוש נפתח עם כל הפרמטרים שלו, ובאישור
  /// החיפוש מוחל עליו במקום (ללא יצירת טאב חדש).
  final SearchingTab? editTab;
  final Function(
    String query,
    Map<String, Map<String, bool>> searchOptions,
    Map<int, List<String>> alternativeWords,
    Map<String, String> spacingValues,
    SearchMode searchMode,
    int distance,
  )?
  onSearch;
  final String? bookTitle;
  final bool returnResultOnSubmit;
  final SearchMode? initialSearchMode;
  final PluginSearchDialogRegistry? pluginSearchDialogRegistry;
  final PluginSearchSubmitLauncher? pluginSearchSubmitLauncher;

  /// ברירת המחדל: [SemanticSearchRepository.instance] (לבדיקות).
  final SemanticSearchRepository? semanticRepository;

  /// ברירת המחדל: [SearchFeedbackService.instance] (לבדיקות).
  final SearchFeedbackConsentStore? semanticConsent;

  /// האם מותרת התצוגה המקדימה של פיתוח; ברירת המחדל [kDebugMode].
  final bool semanticDebugPreview;

  /// בחיפוש בתוך ספר: הספר, שבו מוצע החיפוש החכם כשיש לו וקטורים.
  final Book? semanticBook;

  const SearchDialog({
    super.key,
    this.existingTab,
    this.editTab,
    this.onSearch,
    this.bookTitle,
    this.returnResultOnSubmit = false,
    this.initialSearchMode,
    this.pluginSearchDialogRegistry,
    this.pluginSearchSubmitLauncher,
    this.semanticRepository,
    this.semanticConsent,
    this.semanticDebugPreview = kDebugMode,
    this.semanticBook,
  });

  @override
  State<SearchDialog> createState() => _SearchDialogState();
}

/// מקטעי בורר המצב: שלושת מצבי המנוע והחיפוש החכם.
enum _ModeChoice {
  exact(SearchMode.exact, OtzariaIcons.search_in_quote_24_regular),
  advanced(SearchMode.advanced, FluentIcons.search_info_24_regular),
  fuzzy(SearchMode.fuzzy, OtzariaIcons.search_synonyms_24_regular),
  semantic(null, OtzariaIcons.search_in_star_24_regular);

  const _ModeChoice(this.mode, this.icon);

  /// `null` בחיפוש החכם, שאינו מצב של המנוע הלקסיקלי.
  final SearchMode? mode;
  final IconData icon;

  static _ModeChoice of(SearchMode mode) =>
      values.firstWhere((choice) => choice.mode == mode);

  String get label => mode?.shortLabel ?? kSemanticSearchModeName;

  /// הסבר בשורה אחת, מתחת לשדה בחלונית.
  String get hint => switch (this) {
    exact => 'המילים כפי שהוקלדו, עם צורות המילה שתבחרו.',
    advanced => 'הגדרות לכל מילה בנפרד, מילים חילופיות, מרווחים והחרגה.',
    fuzzy => 'מילים שדומות בכתיב למה שהוקלד.',
    semantic => 'קטעים שעוסקים בעניין שתיארתם, גם במילים אחרות. (ניסיוני)',
  };

  /// במקטע צר: "חכם", כמו "מדויק" ו"מקורב" בלי "חיפוש". השם המלא ב-tooltip.
  String? get narrowLabel => mode == null ? 'חכם' : null;
}

class _SearchDialogState extends State<SearchDialog> {
  /// מתחת לגובה הזה (מקלדת במסך קטן) שדה החיפוש נגלל עם האפשרויות.
  static const double _minPinnedQueryHeight = 320;

  /// מתחת לגובה חלון זה הדיאלוג ממלא את החלון; מעליו 84% ממנו (DD-15).
  static const double _fillWindowBelowHeight = 560;

  /// מאגר הפוקוס של החלון; נשמר כאן כי ב-dispose אסור לחפש ב-context.
  late final FocusRepository _focus;

  late SearchingTab _searchTab;
  late final SearchDialogQuery _query;
  late final SearchQueryWords _words = SearchQueryWords.positive(_searchTab);
  late final SearchQueryWords _negativeWords = SearchQueryWords.negative(
    _searchTab,
  );

  /// רשימת בחירת הספרים פתוחה מתחת לשורה שלה.
  bool _scopeMenuOpen = false;
  final _panelStackKey = GlobalKey();

  /// מקום שורת "ספרים" בחלונית, כל עוד הרשימה שלה פתוחה.
  Rect _scopeRowRect = Rect.zero;
  final FocusNode _scopeRowFocus = FocusNode(debugLabel: 'search-scope-row');

  /// null = פתוח כשיש צורות מילה פעילות בהחרגה; אחרת בחירת המשתמש.
  bool? _negativeOptionsExpanded;

  // שומר על השדה הממוקד כשהוא עובר בין החלק הקבוע לחלק הנגלל.
  final GlobalKey _panelTopKey = GlobalKey();
  FocusRestorer? _focusRestorer;
  bool _indexInProgressWarningDismissed = false;

  /// null = לפי מצב האפשרויות (פתוח כשיש בו הגדרה פעילה); אחרת בחירת המשתמש.
  bool? _moreOptionsExpanded;

  /// אפשרויות המילה של החיפוש הרגיל שמוצגות תמיד; השאר תחת "אפשרויות נוספות".
  static const List<String> _primaryExactOptionKeys = [
    'קידומות דקדוקיות',
    'סיומות דקדוקיות',
    'כתיב מלא/חסר',
  ];

  /// בחירת היקף החיפוש המאוחדת — facets קטגוריאליים (עץ/ספרים) וממדיים
  /// (תקופה/מחבר/ספרי יסוד) יחד. נשלט ע"י [SearchScopeMenu].
  Set<String> _scopeSelection = {'/'};
  PluginFilterSearchScope _pluginScope = PluginFilterSearchScope(const []);

  PluginFilterSearchScope get _pluginSearchScope =>
      _pluginScope = _pluginScope.withSelection(
        _scopeSelection,
        context.read<LibraryBloc?>()?.state.loadedLibrary,
      );
  List<String>? _historyResultFilter;
  final ValueNotifier<bool> _advancedControlsHasFocus = ValueNotifier(false);
  final MenuController _historyMenuController = MenuController();
  final MenuController _defaultsMenuController = MenuController();
  late final VoidCallback _queryListener;
  late final bool _ownsSearchTab;
  late final PluginSearchDialogRegistry _pluginSearchDialogRegistry;
  late final Map<String, bool> _pluginSearchSelections;
  late Map<String, bool> _persistedPluginSelections;

  ResultsOrder _semanticOrder = ResultsOrder.relevance;
  bool _semanticSelected = false;
  late bool _semanticIncludeLexical =
      SearchDefaults.initialSemanticIncludeLexicalForNewSearch(
        scope: _defaultsScope,
      );
  late bool _semanticGroupIdentical =
      SearchDefaults.initialSemanticGroupIdenticalForNewSearch(
        scope: _defaultsScope,
      );
  bool _semanticSubmitted = false;
  SemanticSearchHistory? _historySemanticSearch;
  StreamSubscription<SemanticSearchState>? _semanticSubscription;

  /// חיפוש שמור (עריכה או היסטוריה) שומר את מצב "מקורב" שבו נעשה.
  bool _showsSavedSearch = false;

  String? _pendingCoverageQuery;
  int _semanticSubmitRevision = 0;
  SemanticSearchBloc? _semanticBloc;
  TabsBloc? _tabsBloc;

  /// החיפוש נשלח לכרטיסייה חדשה, ולכן [SearchDialog.existingTab] זמני ומיותר.
  bool _existingTabHandedOff = false;

  /// חיפוש בתוך ספר פתוח, בדיאלוג; אחרת חיפוש בספרייה, בחלונית.
  bool get _inBook =>
      widget.bookTitle != null ||
      widget.onSearch != null ||
      widget.returnResultOnSubmit ||
      widget.semanticBook != null;

  /// חיפוש בספרייה, חדש או בעריכה, או בתוך ספר שנמסר כ-[SearchDialog.semanticBook].
  bool get _supportsSemanticMode => widget.semanticBook != null || !_inBook;

  SemanticSearchTab? get _editedSemanticTab => switch (widget.editTab) {
    final SemanticSearchTab tab => tab,
    _ => null,
  };

  String? get _lockedSemanticBookFacet =>
      _editedSemanticTab?.lockedBookFacet ??
      _historySemanticSearch?.lockedBookFacet;

  /// הספר שהדיאלוג נעול לחיפוש בו, אם יש.
  String? get _semanticBookFacet {
    final book = widget.semanticBook;
    return _lockedSemanticBookFacet ??
        (book == null
            ? null
            : FacetHelper.buildBookFacet(
                FacetHelper.resolveCategoryPath(book),
                book,
              ));
  }

  /// כרטיסייה חכמה בעריכה נשארת חכמה גם לפני שהזמינות נבדקה; אחרת הדיאלוג
  /// נפתח במצב רגיל ו"עדכן חיפוש" פותח כרטיסייה רגילה חדשה (issue #1892).
  bool _semanticVisible(SemanticAvailability? availability) =>
      _editedSemanticTab != null ||
      _historySemanticSearch != null ||
      (availability != null &&
          isSemanticModeVisible(
            availability,
            debug: widget.semanticDebugPreview,
          ) &&
          _semanticBookCovered(availability));

  /// בתוך ספר המצב מוצע רק כשהחיפוש שמיש ולספר יש וקטורים.
  bool _semanticBookCovered(SemanticAvailability availability) {
    final book = widget.semanticBook;
    if (book == null) return true;
    final covered = _semanticBloc?.state.coveredBookFilePaths;
    return availability.isUsable &&
        _hasOwnBookFacet(book) &&
        covered != null &&
        covered.contains(BookIdentity.indexedFilePath(book));
  }

  /// ההתאמה המילולית בחיפוש החכם מחליפה את המקורב רק כשהחכם שמיש בדיאלוג.
  bool _smartSearchUsable(SemanticAvailability? availability) =>
      availability != null &&
      availability.isUsable &&
      _semanticVisible(availability) &&
      _semanticBookCovered(availability);

  /// כשהחכם שמיש "מקורב" מוסתר, ומצב מקורב שאינו של חיפוש שמור עובר למדויק
  /// (#6679, #7686).
  void _leaveHiddenFuzzy(SemanticSearchState semanticState) {
    final config = _searchTab.searchBloc.state.configuration;
    if (_showsSavedSearch ||
        config.searchMode != SearchMode.fuzzy ||
        !_smartSearchUsable(semanticState.availability)) {
      return;
    }
    _searchTab.searchBloc.add(
      SetSearchModeWithoutSearch(SearchMode.exact),
    );
    _swapPreferencesForModeChange(config, SearchMode.exact);
  }

  bool get _isSemanticActive =>
      _semanticSelected && _semanticVisible(_semanticBloc?.state.availability);

  SearchDefaultsScope get _defaultsScope =>
      _inBook || _editedSemanticTab?.lockedBookFacet != null
      ? SearchDefaultsScope.inBook
      : SearchDefaultsScope.library;

  bool get _usesStagedSubmit =>
      widget.onSearch != null ||
      widget.returnResultOnSubmit ||
      widget.editTab != null;

  // גם חיפוש חדש שמגיע עם שאילתה מהספרייה או מאיתור משתמש בסשן.
  bool get _usesDistanceSession =>
      widget.editTab == null && (_ownsSearchTab || !_usesStagedSubmit);

  /// תיבות "ניקוד/טעמים" (ברשת אפשרויות החיפוש המתקדם) מוצגות רק במסלולים
  /// שמריצים חיפוש אינדקס (טאב חדש או עריכת טאב קיים). במסלולי החזרת-תוצאה
  /// (חיפוש בתוך ספר טקסט/PDF) החיפוש רץ מקומית על הספר הפתוח ואינו תומך
  /// בהתאמת ניקוד — הצגת הפקד שם הייתה בחירה שנבלעת בלי השפעה.
  bool get _supportsVocalizedSearch =>
      widget.onSearch == null && !widget.returnResultOnSubmit;

  @override
  void initState() {
    super.initState();
    _focus = FocusRepository.of(context);
    SidePanelScope.maybeOf(context)?.controller.contentBack = () {
      if (!_scopeMenuOpen) return false;
      _closeScopeMenu();
      return true;
    };
    _pluginSearchDialogRegistry =
        widget.pluginSearchDialogRegistry ??
        PluginSearchDialogRegistry.instance;

    // יצירת טאב עם ההקלדה האחרונה
    _ownsSearchTab = widget.existingTab == null;
    _showsSavedSearch = widget.editTab != null;
    if (widget.existingTab != null) {
      _searchTab = widget.existingTab!;
    } else if (widget.editTab != null) {
      // עריכה: עובדים על עותק — הטאב החי מתעדכן רק באישור החיפוש
      _searchTab = SearchingTab.clone(widget.editTab!);
    } else {
      final lastTyping = SearchDialogQuery.loadLastTyping();

      // בלי העדפות תצוגת התוצאות: זה טאב השירות של הדיאלוג, והמיון/האיחוד
      // שלו נראים רק בבקשת החיפוש שנשלחת לתוספים.
      _searchTab = SearchingTab.newSearch(
        "חיפוש",
        lastTyping,
        mode: widget.initialSearchMode,
        withResultPreferences: false,
        defaultsScope: _defaultsScope,
      );
    }
    _query = SearchDialogQuery(
      _searchTab,
      supportsVocalizedSearch: _supportsVocalizedSearch,
      sharesWordSettings: !_inBook,
    );
    if (widget.editTab != null) {
      _openSavedWordSettings(_searchTab.searchBloc.state.configuration);
    }
    // בפוקוס Flutter בוחר את הטקסט רק בשולחן עבודה; מכינים את הבחירה לפני
    // הרכבת השדה כדי שבדיקת הזמינות לא תדרוס בחירת סמן מאוחרת יותר.
    _searchTab.queryController.selection = TextSelection(
      baseOffset: 0,
      extentOffset: _searchTab.queryController.text.length,
    );
    if (widget.existingTab != null) _tabsBloc = context.read<TabsBloc?>();
    if (_supportsSemanticMode) {
      _semanticBloc = SemanticSearchBloc(
        repository:
            widget.semanticRepository ?? SemanticSearchRepository.instance,
      )..add(const SemanticSearchStarted());
      _semanticSubscription = _semanticBloc!.stream.listen(_leaveHiddenFuzzy);
      final book = widget.semanticBook;
      if (book != null && _hasOwnBookFacet(book)) {
        _semanticBloc!.add(const SemanticCoveredBooksRequested());
      }
      // מצב מבוקש במפורש (קיצור חיפוש מתקדם, איתור) וכרטיסייה בעריכה
      // גוברים על זיכרון הסשן.
      _semanticSelected =
          _editedSemanticTab != null ||
          (SearchDefaults.initialSemanticForNewSearch(scope: _defaultsScope) &&
              widget.semanticBook == null &&
              widget.initialSearchMode == null &&
              widget.existingTab == null &&
              widget.editTab == null);
    }
    _pluginSearchSelections = Map<String, bool>.from(
      _searchTab.searchBloc.state.configuration.pluginSearchSelections,
    );
    _persistedPluginSelections = Map<String, bool>.from(
      PluginSearchSelectionPreferences.load(),
    );

    final persisted = SearchScopePreferences.load();
    final initialScopeFacets = _searchTab.searchBloc.state.searchScopeFacets;
    // ה-scope של הטאב עשוי לשאת גם facets ממדיים (תקופה/מחבר/ספרי יסוד) —
    // מפצלים: הקטגוריות והממדים מתאחדים לבחירה אחת עבור תפריט הסינון.
    final initialCategories = FacetHelper.categoryFacetsOf(initialScopeFacets);
    final initialDimensions = FacetHelper.dimensionFacetsOf(
      initialScopeFacets,
    ).toSet();
    // טאב בעריכה כבר חיפש, וההיקף שלו (גם בלי ממדים) הוא מה שמוצג — ההעדפה
    // השמורה היא הבחירה של חיפוש אחר, ו"עדכן חיפוש" היה מצמצם לפיה בשקט.
    final dimensions = initialDimensions.isNotEmpty || widget.editTab != null
        ? initialDimensions
        : SearchScopePreferences.loadDimensionFacets();

    // טאב טרי שנוצר כאן נושא את ברירת המחדל ['/'] — זה אינו scope מפורש,
    // ורק טאב שהגיע מבחוץ (קיים/בעריכה) גובר על ההעדפה השמורה.
    final tabDefinesScope =
        widget.existingTab != null || widget.editTab != null;
    final Set<String> categories;
    if (tabDefinesScope && initialCategories.isNotEmpty) {
      categories = initialCategories.contains('/')
          ? {'/'}
          : Set<String>.from(initialCategories);
    } else {
      categories = persisted.searchAllCategories
          ? {'/'}
          : Set<String>.from(persisted.manualFacets);
    }
    _scopeSelection = {...categories, ...dimensions};
    final editedOptions = _editedSemanticTab?.options;
    if (editedOptions != null) {
      _scopeSelection = editedOptions.facets.toSet();
      _semanticIncludeLexical = editedOptions.includeLexical;
      _semanticGroupIdentical = editedOptions.groupIdenticalText;
      _semanticOrder = editedOptions.order;
    }
    if (_semanticSelected &&
        !_semanticIncludeLexical &&
        _lockedSemanticBookFacet == null &&
        widget.semanticBook == null) {
      _semanticBloc?.add(const SemanticCoveredBooksRequested());
    }

    // מאזין לשינויים בתיבת החיפוש כדי לעדכן את האפשרויות ולשמור את ההקלדה
    _queryListener = () {
      if (!mounted) return;
      final pending = _pendingCoverageQuery;
      if (pending != null && pending != _searchTab.queryController.text) {
        _cancelPendingSemanticSubmit();
      }
      // שמירת ההקלדה הנוכחית (לא בעריכה — כדי לא לדרוס את ההקלדה האחרונה)
      if (widget.editTab != null) return;
      SearchDialogQuery.saveLastTyping(_searchTab.queryController.text);
    };
    _searchTab.queryController.addListener(_queryListener);

    // בקשת פוקוס לתיבת החיפוש + רישום כ-active restorer לשחזור לאחר אירועי חלון
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!SidePanelScope.isSurfaceActive(context)) return;
      _searchTab.searchFieldFocusNode.requestFocus();
      _focusRestorer = _focus.registerActiveRestorer(
        restore: () {
          if (mounted) _searchTab.searchFieldFocusNode.requestFocus();
        },
        canRestore: () =>
            mounted &&
            !_scopeMenuOpen &&
            _searchTab.searchFieldFocusNode.canRequestFocus &&
            SidePanelScope.isSurfaceActive(context),
      );
    });
  }

  /// הגדרות מילים שנשמרו עם חיפוש קודם, בצורה שהחלונית מציגה ועורכת.
  void _openSavedWordSettings(SearchConfiguration configuration) {
    if (_inBook) return;
    for (final words in [_words, _negativeWords]) {
      words
        ..openWordOptions()
        ..openSpacing(
          words.negative ? 0 : configuration.distance,
          anyOrder: !words.negative && configuration.anyOrder,
        );
    }
  }

  Widget _buildIndexWarning() {
    return IndexingWarningContainer(
      inProgressDismissed: _indexInProgressWarningDismissed,
      onDismiss: () => setState(() => _indexInProgressWarningDismissed = true),
      // הרווח בבאנר עצמו: בלי אזהרה אין רווח ריק מעל בורר המצב.
      margin: const EdgeInsetsDirectional.only(
        top: AppTokens.spaceXS,
        bottom: 12,
      ),
    );
  }

  /// מסך ריק במקום פקדי החיפוש כשאין אינדקס — עם בניית אינדקס או מעבר
  /// להגדרות הספרייה.
  Widget _buildIndexMissingState(IndexingState indexingState) {
    final cs = Theme.of(context).colorScheme;
    final isBuilding = indexingState is IndexingInProgress;
    final processed = indexingState.booksProcessed ?? 0;
    final total = indexingState.totalBooks ?? 0;
    // אינדקס בסכמה ישנה אינו נפתח, ואינדוקס רגיל נדחה עליו עד שיאופס.
    final provider = TantivyDataProvider.instance;
    final resetFailed = provider.indexResetFailed.value;
    final rebuildRequired = provider.requiresManualReindex;
    return OtzariaEmptyState.large(
      icon: OtzariaIcons.search_24_regular,
      title: isBuilding
          ? context.settingsText('אינדקס החיפוש בבנייה')
          : rebuildRequired
          ? context.settingsText('אינדקס החיפוש דורש בנייה מחדש')
          : context.settingsText('אינדקס החיפוש לא קיים'),
      message: isBuilding
          ? context.settingsText(
              'החיפוש ייפתח אחרי שהספרים הראשונים ייכנסו לאינדקס, ושאר הספרים יתווספו בהדרגה. ניתן להמשיך לעיין בספרים בינתיים.',
            )
          : resetFailed
          ? LibraryMessages.searchIndexResetFailed
          : rebuildRequired
          ? context.settingsText(
              'האינדקס הקיים נבנה בגרסה קודמת של מנוע החיפוש, ויש לבנות אותו מחדש כדי לחפש. הבנייה רצה ברקע, וניתן להמשיך לעיין בספרים בינתיים.',
            )
          : context.settingsText(
              'כדי לחפש בתוכן הספרים יש לבנות תחילה את אינדקס החיפוש. הבנייה רצה ברקע, וניתן להמשיך לעיין בספרים בינתיים.',
            ),
      body: isBuilding
          ? Column(
              children: [
                LinearProgressIndicator(
                  value: total > 0 ? processed / total : null,
                ),
                if (total > 0) ...[
                  const SizedBox(height: AppTokens.spaceSM),
                  Text(
                    context.settingsText(
                      '{processed} מתוך {total} ספרים',
                      args: {'processed': processed, 'total': total},
                    ),
                    style: TextStyle(color: cs.onSurfaceVariant),
                  ),
                ],
              ],
            )
          : null,
      actions: [
        if (!isBuilding)
          // אינדוקס בזמן העדכון היה קורא ממסד שהעדכון סוגר ומחליף.
          ValueListenableBuilder<bool>(
            valueListenable: TantivyDataProvider.instance.isIndexingDeferred,
            builder: (context, deferred, _) => deferred
                ? Text(
                    context.settingsText(
                      'האינדקס ייבנה אוטומטית בסיום עדכון הספרייה.',
                    ),
                    style: TextStyle(color: cs.onSurfaceVariant),
                    textAlign: TextAlign.center,
                  )
                : ActionButton.recommended(
                    text: rebuildRequired
                        ? context.settingsText('אפס ובנה מחדש')
                        : context.settingsText('בנה אינדקס'),
                    icon: FluentIcons.play_24_regular,
                    onPressed: () async {
                      final indexingBloc = context.read<IndexingBloc>();
                      // העץ המלא: העץ של LibraryBloc מסונן מהסתרות.
                      final library = await DataRepository.instance.library;
                      indexingBloc.add(
                        rebuildRequired
                            ? ResetAndIndex(library)
                            : StartIndexing(library),
                      );
                    },
                  ),
          ),
        ActionButton.neutral(
          text: context.settingsText('הגדרות ספרייה'),
          icon: FluentIcons.settings_24_regular,
          onPressed: () {
            final mainScreen = AppWindowKeys.of(
              context,
            ).mainWindowScreen.currentState;
            SidePanelScope.closeSurface(context);
            mainScreen?.handleInternalDeepLink(
              'otzaria://open/settings/library',
            );
          },
        ),
      ],
    );
  }

  /// אפשרויות המילה של החיפוש הרגיל (מדויק): שגיאות כתיב, קידומות/סיומות
  /// דקדוקיות, כתיב מלא/חסר וחלק ממילה — מוחלות גלובלית על כל מילות
  /// השאילתה. בקשה עם אפשרות פעילה רצה בפועל דרך המסלול המתקדם של המנוע
  /// (ראה gateway), כך שאין צורך בשינוי מנוע.
  Widget _buildExactOptionsRow(
    Set<String> disabledOptionIds,
    List<String> keys, {
    List<Widget> trailing = const [],
  }) {
    return Align(
      child: Wrap(
        alignment: WrapAlignment.center,
        spacing: AppTokens.spaceSM,
        runSpacing: AppDensity.of(context).spacing(AppTokens.spaceXS),
        children: [
          for (final key in keys) _buildExactOption(key, disabledOptionIds),
          ...trailing,
        ],
      ),
    );
  }

  Widget _buildExactOption(String key, Set<String> disabledOptionIds) =>
      WordOptionChip(
        option: key,
        selected: _searchTab.globalSearchOptions[key] ?? false,
        onSelected:
            disabledOptionIds.contains(
              SearchQueryBuilder.pluginOptionIdByWordOptionKey[key],
            )
            ? null
            : (selected) {
                setState(() {
                  _searchTab.globalSearchOptions[key] = selected;
                  // במצב הרגיל אין עורך פר-מילה — הסימון תמיד גלובלי.
                  _searchTab.useGlobalSearchOptions.value = true;
                });
                _searchTab.searchOptionsChanged.value++;
              },
      );

  void _setWordOrder(bool keepOrder) => _searchTab.searchBloc.add(
    _usesStagedSubmit
        ? UpdateWordOrderWithoutSearch(!keepOrder)
        : UpdateWordOrder(!keepOrder),
  );

  /// "שמור על סדר המילים המקורי" בחיפוש הרגיל, בסגנון שאר אפשרויות המילה.
  Widget _buildWordOrderChip(SearchState state) {
    return Tooltip(
      message: context.settingsText(
        'כשמבוטל, מילות החיפוש נמצאות בכל סדר בתוך מגבלת המרווח.',
      ),
      child: FilterChip(
        key: const ValueKey('search-word-order-chip'),
        label: Text(context.settingsText('שמור על סדר המילים המקורי')),
        visualDensity: VisualDensity.compact,
        showCheckmark: false,
        selected: !state.anyOrder,
        onSelected: _setWordOrder,
      ),
    );
  }

  /// קביעת מצב החיפוש הנוכחי כמצב שבו ייפתח כל חיפוש חדש. הפריט בתפריט
  /// נלחץ בטעות, ולכן השמירה עוברת דרך אישור. [mode] הוא null במצב החכם.
  /// במצב הרגיל והמתקדם האישור שומר כברירת מחדל גם את האפשרויות שבחלונית,
  /// אלא אם המשתמש ביטל את הסימון (issue #5185).
  Future<void> _confirmSetModeAsDefault(SearchMode? mode) async {
    final modeLabel = context.settingsText(
      mode?.shortLabel ?? kSemanticSearchModeLabel,
    );
    final message = context.settingsText(
      _defaultsScope == SearchDefaultsScope.inBook
          ? 'כל חיפוש חדש בתוך ספר ייפתח מעכשיו במצב "{mode}". ניתן לשנות זאת שוב בכל עת.'
          : 'כל חיפוש חדש ייפתח מעכשיו במצב "{mode}". ניתן לשנות זאת שוב בכל עת.',
      args: {'mode': modeLabel},
    );
    var withOptions = mode == SearchMode.exact || mode == SearchMode.advanced;
    // פר-מילה ("זהה לכל המילים" כבוי) המפה הגלובלית אינה המוצג בחלונית,
    // ולכן נשמרים רק המרווח וסדר המילים.
    final perWord =
        mode == SearchMode.advanced && !_searchTab.useGlobalSearchOptions.value;
    final confirmed = await showTwoActionsDialog(
      context: context,
      title: context.settingsText('קביעת מצב ברירת המחדל'),
      content: withOptions ? null : message,
      customContent: withOptions
          ? StatefulBuilder(
              builder: (context, setDialogState) => Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(message),
                  CheckboxListTile(
                    value: withOptions,
                    onChanged: (value) =>
                        setDialogState(() => withOptions = value ?? false),
                    controlAffinity: ListTileControlAffinity.leading,
                    contentPadding: EdgeInsets.zero,
                    title: Text(
                      context.settingsText(
                        perWord
                            ? 'כולל המרווח וסדר המילים הנוכחיים'
                            : 'כולל האפשרויות הנוכחיות',
                      ),
                    ),
                  ),
                ],
              ),
            )
          : null,
      cancelText: context.settingsText('ביטול'),
      confirmText: context.settingsText('קבע כברירת מחדל'),
    );
    if (confirmed != true || !mounted) return;
    if (mode == null) {
      SearchDefaults.saveSemanticDefault(scope: _defaultsScope);
    } else {
      SearchDefaults.saveModeDefault(mode, scope: _defaultsScope);
    }
    if (withOptions) {
      final state = _searchTab.searchBloc.state;
      final options = Map.of(_searchTab.globalSearchOptions);
      if (mode == SearchMode.exact) {
        SearchDefaults.saveExactDefaults(options, scope: _defaultsScope);
      } else if (!perWord) {
        SearchDefaults.saveDefaults(options, scope: _defaultsScope);
        SearchDefaults.saveMatchPolicyDefault(
          state.configuration.matchPolicy,
          scope: _defaultsScope,
        );
      }
      SearchDefaults.saveDistanceDefault(
        state.distance,
        mode: mode!,
        scope: _defaultsScope,
      );
      SearchDefaults.saveAnyOrderDefault(state.anyOrder, scope: _defaultsScope);
    }
    UiSnack.show(
      !withOptions
          ? LibraryMessages.searchModeSetAsDefault(modeLabel)
          : perWord
          ? LibraryMessages.searchModeAndSpacingSetAsDefault(modeLabel)
          : LibraryMessages.searchModeAndOptionsSetAsDefault(modeLabel),
    );
  }

  Map<String, bool> _wordOptionDefaults(bool isExact) => isExact
      ? SearchDefaults.loadExactDefaults(scope: _defaultsScope)
      : SearchDefaults.loadDefaults(scope: _defaultsScope);

  /// מחזיר את אפשרויות המילה, המרווח, סדר המילים ומדיניות ההתאמה לברירות
  /// המחדל השמורות של המצב הנוכחי.
  void _resetOptionsToDefaults() {
    final bloc = _searchTab.searchBloc;
    final mode = bloc.state.configuration.searchMode;
    final isExact = mode == SearchMode.exact;
    setState(() {
      _searchTab.globalSearchOptions
        ..clear()
        ..addAll(_wordOptionDefaults(isExact));
      if (!isExact) _searchTab.searchOptions.clear();
      if (!_inBook) _words.clearCustomizations();
    });
    _searchTab.searchOptionsChanged.value++;
    final savedDistance = SearchDefaults.loadDistanceDefault(
      mode,
      scope: _defaultsScope,
    );
    final savedPolicy = SearchDefaults.loadMatchPolicyDefault(
      scope: _defaultsScope,
    );
    // הכל בשקט, וחיפוש אחד בסוף — כמו בבורר הטווח.
    bloc.add(UpdateDistanceWithoutSearch(savedDistance));
    bloc.add(
      UpdateWordOrderWithoutSearch(
        SearchDefaults.loadAnyOrderDefault(scope: _defaultsScope),
      ),
    );
    if (!isExact) {
      bloc.add(UpdateProximityScopeWithoutSearch(savedPolicy.proximityScope));
      bloc.add(
        UpdateWordMatchModeWithoutSearch(
          savedPolicy.wordMatchMode,
          count: savedPolicy.wordMatchCount,
        ),
      );
    }
    if (!_usesStagedSubmit) bloc.add(const RerunSearch());
  }

  /// היקף הספרים נבחר רק בחיפוש בספרייה שאינו נעול לספר אחד.
  bool get _hasScopeFilter => !_inBook && _semanticBookFacet == null;

  /// האם סינון הספרים או אפשרויות החיפוש שונים מברירת המחדל (issue #7145).
  bool _differsFromDefaults(SearchState state) {
    if (_hasScopeFilter && !isWholeLibrarySelection(_scopeSelection)) {
      return true;
    }
    if (_isSemanticActive) {
      return !_inBook &&
          (!_semanticIncludeLexical ||
              !_semanticGroupIdentical ||
              _semanticOrder != ResultsOrder.relevance);
    }
    final mode = state.configuration.searchMode;
    if (mode == SearchMode.fuzzy) return false;
    final isExact = mode == SearchMode.exact;
    if (!_inBook &&
        !isExact &&
        (_words.hasAnyCustomization ||
            _negativeWords.words.isNotEmpty ||
            _searchTab.useSavedAlternatives)) {
      return true;
    }
    final defaults = _wordOptionDefaults(isExact);
    final options = _searchTab.globalSearchOptions;
    final policy = SearchDefaults.loadMatchPolicyDefault(scope: _defaultsScope);
    return {...defaults.keys, ...options.keys}.any(
          (key) => (options[key] ?? false) != (defaults[key] ?? false),
        ) ||
        state.distance !=
            SearchDefaults.loadDistanceDefault(mode, scope: _defaultsScope) ||
        state.anyOrder !=
            SearchDefaults.loadAnyOrderDefault(scope: _defaultsScope) ||
        (!isExact &&
            (_searchTab.searchOptions.values.any(
                  (wordOptions) => wordOptions.containsValue(true),
                ) ||
                state.proximityScope != policy.proximityScope ||
                state.wordMatchMode != policy.wordMatchMode ||
                (state.wordMatchMode == WordMatchMode.atLeast &&
                    state.wordMatchCount != policy.wordMatchCount)));
  }

  /// סינון הספרים והאפשרויות חוזרים לברירת המחדל, ומילות החיפוש נשארות —
  /// חיפוש זהה עם סינון אחר הוא השימוש הנפוץ (issue #7145).
  void _resetSearch(SearchState state) {
    if (_hasScopeFilter) _onScopeChanged({'/'});
    if (_isSemanticActive) {
      _setSemanticIncludeLexical(true);
      _setSemanticGroupIdentical(true);
      _setSemanticOrder(ResultsOrder.relevance);
      return;
    }
    if (state.configuration.searchMode == SearchMode.fuzzy) return;
    if (!_inBook) {
      _searchTab.useSavedAlternatives = false;
      _searchTab.negativeQueryController.clear();
      _negativeWords.sharedOptions.clear();
      _negativeWords.clearCustomizations();
    }
    _resetOptionsToDefaults();
  }

  /// "איפוס חיפוש" בחיפוש בתוך ספר: כפתור אייקון בשדה החיפוש.
  Widget _buildResetFilterButton(SearchState state) {
    return ListenableBuilder(
      listenable: _searchTab.searchOptionsChanged,
      builder: (context, _) {
        if (!_differsFromDefaults(state)) return const SizedBox.shrink();
        return OtzariaSearchFieldButton(
          key: const ValueKey('search-dialog-reset-filter'),
          icon: FluentIcons.arrow_reset_24_regular,
          tooltip: context.settingsText('איפוס חיפוש'),
          onPressed: () => _resetSearch(state),
        );
      },
    );
  }

  /// תפריט ברירות המחדל של המצב הנוכחי — פעולה נדירה, ולכן בתפריט
  /// בשורה התחתונה ולא בגוף החלונית.
  Widget _buildDefaultsMenu(
    SearchState state, {
    required bool semanticActive,
  }) {
    final mode = state.configuration.searchMode;
    // אפשרויות המילה והמרווח שייכים למצב הלקסיקלי, ואינם חלים על החכם.
    final hasWordOptions = !semanticActive && mode != SearchMode.fuzzy;
    final isExact = mode == SearchMode.exact;
    final disabledOptionIds = _disabledSearchOptionIds(state);
    final defaults = _wordOptionDefaults(isExact);
    // "ניקוד"/"טעמים" מוצעות רק במסלולים שתומכים בחיפוש מנוקד — כברירת
    // מחדל הן מגבילות כל חיפוש חדש לטקסטים מנוקדים בלבד.
    final keys = isExact
        ? SearchQueryBuilder.exactWordOptionKeys
        : [
            ...SearchQueryBuilder.availableWordOptionKeys,
            ...SearchQueryBuilder.advancedOnlyWordOptionKeys,
            if (_supportsVocalizedSearch)
              ...SearchQueryBuilder.vocalizedWordOptionKeys,
          ];

    void saveDefault(String key, bool checked) {
      setState(() {
        final updated = {...defaults, key: checked};
        if (isExact) {
          SearchDefaults.saveExactDefaults(updated, scope: _defaultsScope);
          _searchTab.useGlobalSearchOptions.value = true;
        } else {
          SearchDefaults.saveDefaults(updated, scope: _defaultsScope);
        }
        // שינוי ברירת מחדל מוחל מיד גם על הסימון בחלונית הפתוחה
        _searchTab.globalSearchOptions[key] = checked;
      });
      _searchTab.searchOptionsChanged.value++;
    }

    void saveAnyOrderDefault(bool keepOrder) {
      setState(
        () => SearchDefaults.saveAnyOrderDefault(
          !keepOrder,
          scope: _defaultsScope,
        ),
      );
      // כמו אפשרויות המילה: ברירת מחדל חדשה מוחלת מיד גם על החלונית הפתוחה.
      _setWordOrder(keepOrder);
    }

    void saveMatchPolicyDefault() {
      final policy = state.configuration.matchPolicy;
      setState(
        () => SearchDefaults.saveMatchPolicyDefault(
          policy,
          scope: _defaultsScope,
        ),
      );
      UiSnack.show(
        LibraryMessages.proximitySetAsDefault(
          policy.proximityScope.label,
          policy.wordMatchMode == WordMatchMode.atLeast
              ? 'לפחות ${policy.wordMatchCount} מילים'
              : policy.wordMatchMode.label,
        ),
      );
    }

    return MenuAnchor(
      controller: _defaultsMenuController,
      menuChildren: [
        MenuItemButton(
          key: const ValueKey('search-dialog-default-mode'),
          leadingIcon: const Icon(FluentIcons.bookmark_24_regular),
          onPressed: () =>
              _confirmSetModeAsDefault(semanticActive ? null : mode),
          child: Text(context.settingsText('קבע מצב זה כברירת מחדל')),
        ),
        if (hasWordOptions)
          _BottomAlignedSubmenuButton(
            menuChildren: [
              for (final key in keys)
                CheckboxMenuButton(
                  value: defaults[key] ?? false,
                  closeOnActivate: false,
                  onChanged:
                      disabledOptionIds.contains(
                        SearchQueryBuilder.pluginOptionIdByWordOptionKey[key],
                      )
                      ? null
                      : (checked) => saveDefault(key, checked ?? false),
                  child: Text(isExact ? context.settingsText(key) : key),
                ),
              const Divider(height: 8),
              MenuItemButton(
                closeOnActivate: false,
                onPressed: () {
                  setState(() {
                    SearchDefaults.saveDistanceDefault(
                      state.distance,
                      mode: mode,
                      scope: _defaultsScope,
                    );
                  });
                  UiSnack.show(
                    isExact
                        ? LibraryMessages.distanceSetAsDefault(state.distance)
                        : LibraryMessages.advancedDistanceSetAsDefault(
                            state.distance,
                          ),
                  );
                },
                child: Text(
                  context.settingsText(
                    'קבע את המרווח הנוכחי ({distance}) כברירת מחדל',
                    args: {'distance': state.distance},
                  ),
                ),
              ),
              CheckboxMenuButton(
                key: const ValueKey('search-dialog-default-word-order'),
                value: !SearchDefaults.loadAnyOrderDefault(
                  scope: _defaultsScope,
                ),
                closeOnActivate: false,
                onChanged: (checked) => saveAnyOrderDefault(checked ?? true),
                child: Text(context.settingsText('שמור על סדר המילים המקורי')),
              ),
              if (!isExact)
                MenuItemButton(
                  key: const ValueKey('search-dialog-default-proximity'),
                  closeOnActivate: false,
                  onPressed: saveMatchPolicyDefault,
                  child: Text(
                    context.settingsText(
                      'קבע את טווח הקרבה הנוכחי ({scope}) כברירת מחדל',
                      args: {
                        'scope': _matchPolicyLabel(
                          state.configuration.matchPolicy,
                        ),
                      },
                    ),
                  ),
                ),
            ],
            leadingIcon: const Icon(FluentIcons.options_24_regular),
            child: Text(
              isExact
                  ? context.settingsText('קביעת ברירת מחדל לחיפוש רגיל')
                  : context.settingsText('קביעת ברירת מחדל לחיפוש מתקדם'),
            ),
          ),
        if (hasWordOptions)
          MenuItemButton(
            leadingIcon: const Icon(FluentIcons.arrow_reset_24_regular),
            onPressed: _resetOptionsToDefaults,
            child: Text(context.settingsText('חזרה לברירת מחדל')),
          ),
      ],
      // ה-tooltip דרך הכפתור ולא כעטיפה: בתוך MenuAnchor.builder עטיפה
      // חיצונית מתמזגת לצומת הסמנטיקה של עוגן התפריט (issue #1399).
      builder: (context, controller, _) => IconButton(
        key: const ValueKey('search-dialog-defaults-menu'),
        icon: const Icon(FluentIcons.more_horizontal_24_regular),
        tooltip: context.settingsText('ברירות מחדל לחיפוש'),
        onPressed: () =>
            controller.isOpen ? controller.close() : controller.open(),
      ),
    );
  }

  String _matchPolicyLabel(SearchMatchPolicy policy) {
    final mode = policy.wordMatchMode == WordMatchMode.atLeast
        ? context.settingsText(
            'לפחות {count} מילים',
            args: {'count': policy.wordMatchCount},
          )
        : context.settingsText(policy.wordMatchMode.label);
    return '${context.settingsText(policy.proximityScope.label)} · $mode';
  }

  bool _canRestoreHistory(Bookmark bookmark) {
    if (!bookmark.isSearch) return false;
    final search = bookmark.semanticSearch;
    if (search == null) return true;
    if (!_supportsSemanticMode) return false;
    final edited = _editedSemanticTab;
    if (edited != null) return search.lockedBookFacet == edited.lockedBookFacet;
    final book = widget.semanticBook;
    return book == null ||
        (_hasOwnBookFacet(book) &&
            search.lockedBookFacet ==
                FacetHelper.buildBookFacet(
                  FacetHelper.resolveCategoryPath(book),
                  book,
                ));
  }

  void _restoreSemanticHistory(SemanticSearchHistory search) {
    _cancelPendingSemanticSubmit();
    _searchTab.replaceQueryWordSettings(
      search.options.query,
      alternatives: const {},
      spacing: const {},
    );
    setState(() {
      _historySemanticSearch = search;
      _semanticSelected = true;
      _semanticIncludeLexical = search.options.includeLexical;
      _semanticGroupIdentical = search.options.groupIdenticalText;
      _semanticOrder = search.options.order;
      _scopeSelection = search.options.facets.toSet();
      _historyResultFilter = null;
    });
    if (!_semanticIncludeLexical && _lockedSemanticBookFacet == null) {
      _semanticBloc?.add(const SemanticCoveredBooksRequested());
    }
    _historyMenuController.close();
    _searchTab.searchFieldFocusNode.requestFocus();
  }

  // רשומה נעולה לספר אחר אינה יכולה להחליף את ספרו של הדיאלוג הנוכחי.
  Widget _buildHistoryDropdown() {
    return BlocBuilder<HistoryBloc, HistoryState>(
      builder: (context, state) {
        final recentSearches = state.history
            .where(_canRestoreHistory)
            .take(50)
            .toList();
        return SearchHistoryMenu(
          entries: recentSearches,
          onRemove: (bookmark) => context.read<HistoryBloc>().add(
            RemoveHistory(state.history.indexOf(bookmark), bookmark: bookmark),
          ),
          onSelect: (bookmark) {
            final semantic = bookmark.semanticSearch;
            if (semantic != null) {
              _restoreSemanticHistory(semantic);
              return;
            }

            // תחום של חיפוש מילולי עשוי לכלול ספר שאינו נתמך בחיפוש חכם.
            final restoreLibrarySearch =
                _supportsSemanticMode && !_isSemanticActive;
            final configuration = restoreLibrarySearch
                ? bookmark.restoredSearchConfiguration
                : null;
            // חיפוש היסטורי מורחב משוחזר במצב פר-מילה.
            final options = bookmark.searchOptions;
            if (options != null || restoreLibrarySearch) {
              final exactOptions = configuration?.searchMode == SearchMode.exact
                  ? SearchQueryBuilder.globalOptionsFromPerWord(
                      options ?? const {},
                      query: bookmark.book.title,
                    )
                  : null;
              _searchTab.searchOptions
                ..clear()
                ..addAll(exactOptions == null ? options ?? const {} : const {});
              _searchTab.globalSearchOptions
                ..clear()
                ..addAll(exactOptions ?? const {});
              _searchTab.useGlobalSearchOptions.value = exactOptions != null;
            }
            _searchTab.replaceQueryWordSettings(
              bookmark.book.title,
              alternatives: bookmark.alternativeWords ?? const {},
              spacing: bookmark.spacingValues ?? const {},
            );
            _historyResultFilter = null;
            if (configuration != null) {
              final scope = bookmark.searchScopeFacets;
              setState(() {
                _showsSavedSearch = true;
                _scopeSelection = scope == null || scope.isEmpty
                    ? {'/'}
                    : scope.toSet();
                _historyResultFilter = bookmark.searchFilterFacets;
              });
              _searchTab.useSavedAlternatives = false;
              _searchTab.replaceQueryWordSettings(
                bookmark.negativeSearchText ?? '',
                alternatives: bookmark.negativeAlternativeWords ?? const {},
                spacing: bookmark.negativeSpacingValues ?? const {},
                negative: true,
              );
              _searchTab.negativeSearchOptions
                ..clear()
                ..addAll(bookmark.negativeSearchOptions ?? {});
              _searchTab.negativeGlobalSearchOptions.clear();
              _searchTab.useGlobalNegativeSearchOptions.value = false;
              _searchTab.searchBloc
                ..add(SetSearchModeWithoutSearch(configuration.searchMode))
                ..add(UpdateDistanceWithoutSearch(configuration.distance))
                ..add(
                  UpdateProximityScopeWithoutSearch(
                    configuration.proximityScope,
                  ),
                )
                ..add(
                  UpdateWordMatchModeWithoutSearch(
                    configuration.wordMatchMode,
                    count: configuration.wordMatchCount,
                  ),
                )
                ..add(UpdateWordOrderWithoutSearch(configuration.anyOrder));
            }
            _openSavedWordSettings(
              configuration ?? _searchTab.searchBloc.state.configuration,
            );

            _historyMenuController.close();
            _searchTab.searchFieldFocusNode.requestFocus();
          },
        );
      },
    );
  }

  @override
  void dispose() {
    final restorer = _focusRestorer;
    if (restorer != null) _focus.unregisterActiveRestorer(restorer);
    _searchTab.queryController.removeListener(_queryListener);
    _advancedControlsHasFocus.dispose();
    _scopeRowFocus.dispose();
    _semanticSubscription?.cancel();
    _semanticBloc?.close();
    final config = _searchTab.searchBloc.state.configuration;
    if (_usesDistanceSession && config.searchMode != SearchMode.fuzzy) {
      SearchDefaults.rememberSessionDistance(
        config.distance,
        config.searchMode,
        scope: _defaultsScope,
      );
    }
    _disposeHandedOffExistingTab();
    if (_ownsSearchTab) {
      // מצב החיפוש והפרמטרים (אפשרויות לפי מצב + מרווח) נשמרים לסשן
      // הנוכחי; בהפעלה הבאה חוזרים לברירת המחדל (חיפוש רגיל). עריכה
      // נשמרת רק כשהוגשה — ב-[_applyEditToTarget].
      if (widget.editTab == null) _rememberSessionSearchState(config);
      _searchTab.dispose();
    }
    super.dispose();
  }

  /// מצב החיפוש, האפשרויות לפי מצב, הסדר וטווח הקרבה — לזיכרון הסשן.
  void _rememberSessionSearchState(SearchConfiguration config) {
    _rememberSessionOptionsForMode(config.searchMode);
    SearchDefaults.rememberSessionMode(
      config.searchMode,
      scope: _defaultsScope,
    );
    if (config.searchMode != SearchMode.fuzzy) {
      SearchDefaults.rememberSessionAnyOrder(
        config.anyOrder,
        scope: _defaultsScope,
      );
    }
    if (config.searchMode == SearchMode.advanced) {
      SearchDefaults.rememberSessionMatchPolicy(
        config.matchPolicy,
        scope: _defaultsScope,
      );
    }
  }

  /// טאב זמני שנמסר לדיאלוג (איתור, ספרייה) ואינו פתוח — נסגר עם ה-bloc שלו.
  void _disposeHandedOffExistingTab() {
    final existing = widget.existingTab;
    final tabsBloc = _tabsBloc;
    if (existing == null || !_existingTabHandedOff || tabsBloc == null) return;
    final open = tabsBloc.state.tabs.expand(leafPanes);
    if (!open.any((tab) => identical(tab, existing))) existing.dispose();
  }

  /// משמר את האפשרויות הגלובליות הנוכחיות לזיכרון-הסשן של [mode].
  void _rememberSessionOptionsForMode(SearchMode mode) {
    switch (mode) {
      case SearchMode.advanced:
        SearchDefaults.rememberSessionOptions(
          _searchTab.globalSearchOptions,
          scope: _defaultsScope,
        );
      case SearchMode.exact:
        SearchDefaults.rememberSessionExactOptions(
          _searchTab.globalSearchOptions,
          scope: _defaultsScope,
        );
      case SearchMode.fuzzy:
        break;
    }
  }

  /// משמר את העדפות הסשן לפי המצב ומחיל את הערכים של המצב החדש.
  void _swapPreferencesForModeChange(
    SearchConfiguration oldConfig,
    SearchMode newMode,
  ) {
    final oldMode = oldConfig.searchMode;
    if (oldMode == newMode) return;
    if (_usesDistanceSession) {
      if (oldMode != SearchMode.fuzzy) {
        SearchDefaults.rememberSessionDistance(
          oldConfig.distance,
          oldMode,
          scope: _defaultsScope,
        );
      }
      if (newMode != SearchMode.fuzzy) {
        _searchTab.searchBloc.add(
          UpdateDistanceWithoutSearch(
            SearchDefaults.initialDistanceForNewSearch(
              newMode,
              scope: _defaultsScope,
            ),
          ),
        );
      }
    }
    if (!_inBook && newMode == SearchMode.exact) {
      _searchTab.useGlobalSearchOptions.value = true;
    }
    if (!_ownsSearchTab || widget.editTab != null) return;
    _rememberSessionOptionsForMode(oldMode);
    if (newMode == SearchMode.fuzzy) {
      return; // אין אפשרויות מילה במקורב; המפה תוחלף בכניסה למצב הבא
    }
    setState(() {
      _searchTab.globalSearchOptions
        ..clear()
        ..addAll(
          SearchDefaults.initialOptionsForMode(newMode, scope: _defaultsScope),
        );
      if (newMode == SearchMode.exact) {
        // במצב הרגיל אין עורך פר-מילה — הסימון תמיד גלובלי.
        _searchTab.useGlobalSearchOptions.value = true;
      }
    });
    _searchTab.searchOptionsChanged.value++;
  }

  void _performSearch() {
    // חלונית שנסגרה עוד מחליקה החוצה, ואסור שתשלח חיפוש נוסף.
    if (!SidePanelScope.isSurfaceActive(context)) return;
    // חסימת חיפוש כשאין אינדקס - חיפוש שמשתמש באינדקס לא יכול לרוץ.
    // אם ה-provider עוד לא הסתיים לטעון, לא חוסמים (השאילתה תמתין ל-engine).
    if (isSearchBlockedByMissingIndex(
      providerInitialized: TantivyDataProvider.instance.isInitialized.value,
    )) {
      UiSnack.showError(LibraryMessages.searchIndexMissing);
      return;
    }
    if (_isSemanticActive || _lockedSemanticBookFacet != null) {
      unawaited(_performSemanticSearch());
      return;
    }

    if (_searchTab.queryController.text.trim().isEmpty) {
      UiSnack.show(LibraryMessages.emptySearchQuery);
      return;
    }

    final normalizedQueries = _query.normalizedQueries(_library);
    final parsedCategory = normalizedQueries.category;
    if (parsedCategory.hasCategoryToken && !parsedCategory.categoryFound) {
      UiSnack.showError(
        LibraryMessages.categoryOrBookNotFound(parsedCategory.notFoundNames),
      );
      return;
    }
    final query = normalizedQueries.query;
    final negativeQuery = normalizedQueries.negativeQuery;
    if (query.isEmpty) {
      UiSnack.show(LibraryMessages.emptySearchQuery);
      return;
    }

    // שמירת מצב החיפוש האחרון
    final currentState = _searchTab.searchBloc.state;
    final currentMode = currentState.configuration.searchMode;
    final (
      positive: normalizedParameters,
      negative: normalizedNegativeParameters,
      alternatives: effectiveAlternatives,
    ) = _query.normalizedParameters(
      query: query,
      negativeQuery: negativeQuery,
    );
    if (widget.returnResultOnSubmit) {
      final requestedPolicy = currentState.configuration.matchPolicyWithSpacing(
        normalizedParameters.customSpacing,
      );
      final wordDefaults = _searchTab.useGlobalSearchOptions.value
          ? SearchQueryBuilder.normalizeGlobalOptionsForMode(
              currentMode,
              _searchTab.globalSearchOptions,
            )
          : null;
      SidePanelScope.closeSurface(
        context,
        SearchDialogResult(
          query: query,
          searchOptions: normalizedParameters.searchOptions,
          alternativeWords: normalizedParameters.alternativeWords,
          spacingValues: normalizedParameters.customSpacing,
          searchMode: currentMode,
          distance: _searchTab.searchBloc.state.distance,
          matchPolicy: currentState.configuration.matchPolicyWithSpacing(
            normalizedParameters.customSpacing,
            query: query,
          ),
          searchTemplate: wordDefaults == null && requestedPolicy.isStandard
              ? null
              : InBookSearchTemplate(
                  wordDefaults: wordDefaults,
                  requestedPolicy: requestedPolicy,
                ),
          pluginSearchSelections: _allPluginSearchSelections(),
        ),
      );
      return;
    }

    if (widget.onSearch != null) {
      final onSearch = widget.onSearch!;
      final searchOptions = normalizedParameters.searchOptions;
      final alternativeWords = normalizedParameters.alternativeWords;
      final spacingValues = normalizedParameters.customSpacing;
      final distance = _searchTab.searchBloc.state.distance;

      SidePanelScope.closeSurface(context);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        onSearch(
          query,
          searchOptions,
          alternativeWords,
          spacingValues,
          currentMode,
          distance,
        );
      });
      return;
    }

    final facetsToSearch = SearchDialogQuery.facetsToSearch(
      parsedCategory,
      _scopeSelection,
    );
    final historyFilter = parsedCategory.categoryFound
        ? null
        : _historyResultFilter;
    final currentFacets = historyFilter ?? facetsToSearch;
    final distance = _searchTab.searchBloc.state.distance;
    final configuration = currentState.configuration;
    final proximityScope = configuration.proximityScope;

    if (_openSelectedPluginSearchTargets(
      query: query,
      negativeQuery: negativeQuery,
      mode: currentMode,
      distance: distance,
      proximityScope: proximityScope,
      facets: currentFacets,
      normalizedParameters: normalizedParameters,
      normalizedNegativeParameters: normalizedNegativeParameters,
    )) {
      if (widget.editTab != null) {
        SearchDialogQuery.saveLastTyping(_searchTab.queryController.text);
      }
      SidePanelScope.closeSurface(context);
      return;
    }

    // מעבר מחיפוש חכם לחיפוש רגיל פותח כרטיסייה חדשה.
    if (widget.editTab != null && _editedSemanticTab == null) {
      _applyEditToTarget(
        query: query,
        negativeQuery: negativeQuery,
        mode: currentMode,
        distance: distance,
        configuration: configuration,
        facetsToSearch: facetsToSearch,
        historyFilter: historyFilter,
        effectiveAlternatives: effectiveAlternatives,
        normalizedParameters: normalizedParameters,
        normalizedNegativeParameters: normalizedNegativeParameters,
      );
      return;
    }

    // יצירת טאב חדש לגמרי - ללא קשר לטאב קודם.
    // ה-configuration מוזרקת בבנייה ולא דרך events אחרי AddTab, אחרת
    // snapshot השמירה של הטאבים מצלם את ברירת המחדל והמצב אובד בהפעלה הבאה.
    final newSearchTab = SearchingTab(
      "חיפוש: $query",
      query,
      initialConfiguration: SearchDefaults.withResultPreferences(
        SearchConfiguration(
          searchMode: currentMode,
          distance: distance,
          proximityScope: proximityScope,
          wordMatchMode: configuration.wordMatchMode,
          wordMatchCount: configuration.wordMatchCount,
          anyOrder: configuration.anyOrder,
          currentFacets: currentFacets,
          searchScopeFacets: facetsToSearch,
          pluginSearchSelections: _allPluginSearchSelections(),
        ),
      ),
    );

    _query.copyParametersTo(
      newSearchTab,
      query: query,
      negativeQuery: negativeQuery,
      effectiveAlternatives: effectiveAlternatives,
    );

    context.read<HistoryBloc>().add(AddHistory(newSearchTab));

    // ביצוע החיפוש בטאב החדש
    newSearchTab.searchBloc.add(
      UpdateSearchQuery(
        query,
        negativeQuery: negativeQuery,
        customSpacing: normalizedParameters.customSpacing,
        alternativeWords: normalizedParameters.alternativeWords,
        searchOptions: normalizedParameters.searchOptions,
        negativeCustomSpacing: normalizedNegativeParameters.customSpacing,
        negativeAlternativeWords: normalizedNegativeParameters.alternativeWords,
        negativeSearchOptions: normalizedNegativeParameters.searchOptions,
      ),
    );

    // גם עריכה שנפתחת כטאב חדש היא החיפוש האחרון (#7860).
    SearchDialogQuery.saveLastTyping(_searchTab.queryController.text);

    SidePanelScope.closeSurface(context);

    // פתיחת טאב חדש תמיד
    _existingTabHandedOff = true;
    final tabsBloc = context.read<TabsBloc>();
    final navigationBloc = context.read<NavigationBloc>();

    tabsBloc.add(AddTab(newSearchTab));

    // מעבר למסך העיון
    navigationBloc.add(const NavigateToScreen(Screen.search));
  }

  Library? get _library => context.read<LibraryBloc>().state.library;

  /// בלי הסכמה או בלי נתונים אין חיפוש; הדיאלוג עצמו אינו רושם דבר.
  Future<void> _performSemanticSearch() async {
    final availability = _semanticBloc?.state.availability;
    if (_semanticSubmitted ||
        _pendingCoverageQuery != null ||
        availability == null ||
        !canRunSemanticSearch(
          availability,
          debug: widget.semanticDebugPreview,
        )) {
      return;
    }
    final book = widget.semanticBook;
    final bookFacet = _semanticBookFacet;
    final input = _searchTab.queryController.text;
    final parsedCategory =
        bookFacet == null && input != _historySemanticSearch?.options.query
        ? parseCategoryQuery(input, _library)
        : null;
    if (parsedCategory != null &&
        parsedCategory.hasCategoryToken &&
        !parsedCategory.categoryFound) {
      UiSnack.showError(
        LibraryMessages.categoryOrBookNotFound(parsedCategory.notFoundNames),
      );
      return;
    }
    final query = parsedCategory?.query ?? input.trim();
    if (query.trim().isEmpty) {
      UiSnack.show(LibraryMessages.emptySearchQuery);
      return;
    }
    var selection = switch ((bookFacet, parsedCategory?.facets)) {
      (final facet?, _) => [
        facet,
        if (_historySemanticSearch != null)
          ...FacetHelper.dimensionFacetsOf(_scopeSelection),
      ],
      (null, final facets?) => [
        ...facets,
        ...FacetHelper.dimensionFacetsOf(_scopeSelection),
      ],
      (null, null) => _scopeSelection,
    };
    final includeLexical = _semanticIncludeLexical;
    Set<String>? covered;
    if (book != null ||
        (bookFacet == null &&
            !includeLexical &&
            availability.isUsable &&
            needsSemanticScopeCoverage(selection))) {
      final revision = ++_semanticSubmitRevision;
      setState(() => _pendingCoverageQuery = input);
      try {
        covered = await _semanticBloc!.repository.loadCoveredBookFilePaths();
      } finally {
        if (mounted && revision == _semanticSubmitRevision) {
          setState(() => _pendingCoverageQuery = null);
        }
      }
      if (!mounted ||
          revision != _semanticSubmitRevision ||
          !_isSemanticActive ||
          !canRunSemanticSearch(
            _semanticBloc!.state.availability,
            debug: widget.semanticDebugPreview,
          ) ||
          !SidePanelScope.isSurfaceActive(context)) {
        return;
      }
    }
    if (book != null &&
        covered?.contains(BookIdentity.indexedFilePath(book)) != true) {
      _semanticBloc!.add(const SemanticCoveredBooksRequested());
      UiSnack.showError(SemanticSearchMessages.unsupportedScope);
      return;
    }
    if (bookFacet == null) {
      final library = _library;
      final isOfficialCategory = officialCategoryFilter(library);
      final isCoveredFacet = coveredFacetFilter(library, covered);
      bool isSupported(String facet) => isSemanticScopeFacetSupported(
        facet,
        includeLexical: includeLexical,
        isOfficialCategory: isOfficialCategory,
        isCoveredFacet: isCoveredFacet,
      );
      if (!includeLexical && parsedCategory?.facets != null) {
        selection = [
          ...parsedCategory!.facetsWithSupportedAuthors(isSupported),
          ...FacetHelper.dimensionFacetsOf(selection),
        ];
      }
      if (!selection.every(isSupported)) {
        UiSnack.showError(SemanticSearchMessages.unsupportedScope);
        return;
      }
    }
    _submitSemanticSearch(
      query,
      semanticScopeFacets(selection),
      lockedBookFacet: bookFacet,
    );
  }

  void _cancelPendingSemanticSubmit() {
    if (_pendingCoverageQuery == null) return;
    _semanticSubmitRevision++;
    setState(() => _pendingCoverageQuery = null);
  }

  // PDF שה-id שלו שאול מספר הטקסט המקביל חולק איתו את ה-facet באינדקס,
  // ולכן אי אפשר לצמצם את החיפוש אליו בלבד.
  static bool _hasOwnBookFacet(Book book) =>
      book is! PdfBook ||
      book.id == null ||
      BookIdentity.indexedFilePath(book) == BookIdentity.keyOf(book);

  void _submitSemanticSearch(
    String query,
    List<String> facets, {
    String? lockedBookFacet,
  }) {
    _semanticSubmitted = true;
    _existingTabHandedOff = !widget.returnResultOnSubmit;
    // החיפוש החכם שהוגש — גם מעריכה — הוא ההקלדה האחרונה (#7860).
    SearchDialogQuery.saveLastTyping(_searchTab.queryController.text);
    if (lockedBookFacet == null) {
      SearchDefaults.rememberSessionSemantic(true, scope: _defaultsScope);
    }
    final options = SemanticQueryOptions(
      query: query,
      facets: facets,
      includeLexical: _semanticIncludeLexical,
      groupIdenticalText: _semanticGroupIdentical,
      order: _semanticOrder,
    );
    final edited = _editedSemanticTab;
    final history = context.read<HistoryBloc>();
    if (edited != null) {
      SidePanelScope.closeSurface(context);
      edited.submit(options);
      history.add(AddHistory(edited));
      return;
    }
    final tab = SemanticSearchTab(
      runOnFirstShow: true,
      options: options,
      lockedBookFacet: lockedBookFacet,
    );
    final tabsBloc = context.read<TabsBloc>();
    final navigationBloc = context.read<NavigationBloc>();
    history.add(AddHistory(tab));
    SidePanelScope.closeSurface(context);
    tabsBloc.add(AddTab(tab));
    navigationBloc.add(const NavigateToScreen(Screen.search));
  }

  SearchFeedbackConsentStore get _semanticConsentStore =>
      widget.semanticConsent ?? SearchFeedbackService.instance;

  Future<void> _grantSemanticConsent() async {
    await _semanticConsentStore.grant();
    if (!mounted) return;
    _semanticBloc?.add(const SemanticSearchStarted());
  }

  Future<void> _declineSemanticConsent() async {
    await _semanticConsentStore.decline();
    SearchDefaults.rememberSessionSemantic(false, scope: _defaultsScope);
    if (mounted) {
      setState(() {
        _semanticSelected = false;
        _historySemanticSearch = null;
      });
    }
  }

  /// מספק את זמינות המצב הסמנטי; `null` כשהמצב אינו נתמך בדיאלוג הזה.
  Widget _withSemanticAvailability(
    Widget Function(SemanticAvailability? availability) builder,
  ) {
    final bloc = _semanticBloc;
    if (bloc == null) return builder(null);
    return BlocBuilder<SemanticSearchBloc, SemanticSearchState>(
      bloc: bloc,
      builder: (context, state) => builder(state.availability),
    );
  }

  void _setSemanticIncludeLexical(bool value) {
    _cancelPendingSemanticSubmit();
    if (!value &&
        widget.semanticBook == null &&
        _lockedSemanticBookFacet == null) {
      _semanticBloc?.add(const SemanticCoveredBooksRequested());
    }
    setState(() => _semanticIncludeLexical = value);
    // עריכת כרטיסייה קיימת אינה משנה את ברירת המחדל לחיפוש חדש.
    if (widget.editTab == null) {
      SearchDefaults.saveSemanticIncludeLexicalDefault(
        value,
        scope: _defaultsScope,
      );
    }
  }

  void _setSemanticGroupIdentical(bool value) {
    _cancelPendingSemanticSubmit();
    setState(() => _semanticGroupIdentical = value);
    if (widget.editTab == null) {
      SearchDefaults.saveSemanticGroupIdenticalDefault(
        value,
        scope: _defaultsScope,
      );
    }
  }

  void _setSemanticOrder(ResultsOrder value) {
    _cancelPendingSemanticSubmit();
    setState(() => _semanticOrder = value);
  }

  Widget _buildSemanticNotices(SemanticAvailability availability) =>
      SemanticModeNotices(
        availability: availability,
        debug: widget.semanticDebugPreview,
        onGrantConsent: _grantSemanticConsent,
        onDeclineConsent: _declineSemanticConsent,
        onDownload: () => _semanticBloc?.add(const SemanticDownloadRequested()),
        onCancelDownload: () =>
            _semanticBloc?.add(const SemanticDownloadCancelRequested()),
      );

  Widget _buildSemanticQueryField() => SemanticQueryField(
    controller: _searchTab.queryController,
    focusNode: _searchTab.searchFieldFocusNode,
    onSubmit: _performSearch,
    trailingAction: _buildHistoryButton(),
    lines: _inBook ? 1 : 3,
    showsHelp: _inBook,
  );

  Widget _buildInBookSemantic(SemanticAvailability availability) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      _buildSemanticNotices(availability),
      if (SemanticModeNotices.canSearch(
        availability,
        debug: widget.semanticDebugPreview,
      ))
        SemanticInBookForm(
          queryField: _buildSemanticQueryField(),
          includeLexical: _semanticIncludeLexical,
          onIncludeLexicalChanged: _setSemanticIncludeLexical,
          groupIdenticalText: _semanticGroupIdentical,
          onGroupIdenticalTextChanged: _setSemanticGroupIdentical,
          order: _semanticOrder,
          onOrderChanged: _setSemanticOrder,
        ),
    ],
  );

  bool _openSelectedPluginSearchTargets({
    required String query,
    required String negativeQuery,
    required SearchMode mode,
    required int distance,
    required SearchScope proximityScope,
    required List<String> facets,
    required SearchModeScopedParameters normalizedParameters,
    required SearchModeScopedParameters normalizedNegativeParameters,
  }) {
    final selections = _allPluginSearchSelections();
    final scope = _pluginSearchScope;
    final targets = _pluginSearchDialogRegistry.getAll().where((record) {
      final item = record.$2;
      return item.openPluginOnSubmit &&
          item.isVisibleIn(mode, scope) &&
          selections[_pluginSelectionKey(record.$1, item.id)] == true;
    }).toList();
    if (targets.isEmpty) return false;

    final request = pluginSearchRequest(
      query: query,
      negativeQuery: negativeQuery,
      mode: mode,
      distance: distance,
      proximityScope: proximityScope,
      facets: facets,
      configuration: _searchTab.searchBloc.state.configuration,
      normalizedParameters: normalizedParameters,
      normalizedNegativeParameters: normalizedNegativeParameters,
    );
    final launch =
        widget.pluginSearchSubmitLauncher ??
        (pluginId, payload) => launchPluginSearch(context, pluginId, payload);
    for (final target in targets) {
      launch(target.$1, {'itemId': target.$2.id, 'request': request});
    }
    return true;
  }

  /// מחיל את פרמטרי הדיאלוג על טאב התוצאות הנערך ומריץ בו את החיפוש מחדש.
  void _applyEditToTarget({
    required String query,
    required String negativeQuery,
    required SearchMode mode,
    required int distance,
    required SearchConfiguration configuration,
    required List<String> facetsToSearch,
    required List<String>? historyFilter,
    required Map<int, List<String>> effectiveAlternatives,
    required SearchModeScopedParameters normalizedParameters,
    required SearchModeScopedParameters normalizedNegativeParameters,
  }) {
    final target = widget.editTab!;
    // החיפוש שהוגש הוא עכשיו החיפוש האחרון: "חיפוש" בסרגל הצד חוזר אליו
    // ולא לשאילתה שלפני העריכה (#7966). הקלדה בלי הגשה אינה נשמרת.
    SearchDialogQuery.saveLastTyping(_searchTab.queryController.text);
    if (mode != SearchMode.fuzzy) {
      SearchDefaults.rememberSessionDistance(
        distance,
        mode,
        scope: _defaultsScope,
      );
    }
    _rememberSessionSearchState(configuration);
    _query.copyParametersTo(
      target,
      query: query,
      negativeQuery: negativeQuery,
      effectiveAlternatives: effectiveAlternatives,
    );
    target.updateTitleFromAppliedQuery(query);

    target.searchBloc.add(SetSearchModeWithoutSearch(mode));
    target.searchBloc.add(UpdateDistanceWithoutSearch(distance));
    target.searchBloc.add(
      UpdateProximityScopeWithoutSearch(configuration.proximityScope),
    );
    target.searchBloc.add(
      UpdateWordMatchModeWithoutSearch(
        configuration.wordMatchMode,
        count: configuration.wordMatchCount,
      ),
    );
    target.searchBloc.add(UpdateWordOrderWithoutSearch(configuration.anyOrder));
    target.searchBloc.add(
      UpdatePluginSearchSelectionsWithoutSearch(_allPluginSearchSelections()),
    );
    // facetsToSearch כבר כולל את ממדי הסינון שנבחרו בדיאלוג (הם אותחלו
    // מה-state של טאב היעד וניתנים לעריכה בדיאלוג עצמו).
    target.searchBloc.add(SetFacetsWithoutSearch(facetsToSearch));
    if (historyFilter != null) {
      target.searchBloc.add(
        SetFacetsWithoutSearch(historyFilter, keepScope: true),
      );
    }
    context.read<HistoryBloc>().add(
      AddHistory(
        target,
        scopeFacets: facetsToSearch,
        filterFacets: historyFilter,
        proximityScope: configuration.proximityScope,
      ),
    );
    target.searchBloc.add(
      UpdateSearchQuery(
        query,
        negativeQuery: negativeQuery,
        customSpacing: normalizedParameters.customSpacing,
        alternativeWords: normalizedParameters.alternativeWords,
        searchOptions: normalizedParameters.searchOptions,
        negativeCustomSpacing: normalizedNegativeParameters.customSpacing,
        negativeAlternativeWords: normalizedNegativeParameters.alternativeWords,
        negativeSearchOptions: normalizedNegativeParameters.searchOptions,
      ),
    );

    final tabsBloc = context.read<TabsBloc>();
    SidePanelScope.closeSurface(context);
    // שמירת הטאבים אחרי שאירועי ה-configuration הסינכרוניים עובדו,
    // אחרת ה-snapshot היה מצלם את המצב הישן של הטאב הנערך.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      tabsBloc.add(const SaveTabs());
    });
  }

  void _onScopeChanged(Set<String> selection) {
    _cancelPendingSemanticSubmit();
    setState(() {
      _scopeSelection = selection;
      _historyResultFilter = null;
    });
    final categories = FacetHelper.categoryFacetsOf(selection).toSet();
    final dimensions = FacetHelper.dimensionFacetsOf(selection).toSet();
    final isAll = categories.isEmpty || categories.contains('/');
    SearchScopePreferences.save(
      searchAllCategories: isAll,
      manualFacets: isAll ? <String>{} : categories,
    );
    SearchScopePreferences.saveDimensionFacets(dimensions);
  }

  // ── שכבת התצוגה ─────────────────────────────────────────────────────

  String _title() => widget.editTab != null
      ? context.settingsText('עריכת חיפוש')
      : widget.bookTitle != null
      ? context.settingsText('חיפוש ב{book}', args: {'book': widget.bookTitle})
      : context.settingsText('חיפוש בספרייה');

  /// בורר מצב החיפוש — מקטעים ברוחב מלא; ההסבר של כל מצב ב-tooltip.
  /// במדידה: האייקונים יורדים והתוויות מתקצרות כשאין להן מקום, ורק כשגם אז
  /// תווית נחתכת (באנגלית ב-320–360, או בטקסט מוגדל) — 2×2 עם התוויות המלאות
  /// (סקירה שלישית של 4.11, q-ss7).
  Widget _buildModeSelector(
    BuildContext context,
    SearchState state,
    SemanticAvailability? semanticAvailability,
  ) {
    final semanticVisible = _semanticVisible(semanticAvailability);
    var current = _semanticSelected && semanticVisible
        ? _ModeChoice.semantic
        : _ModeChoice.of(state.configuration.searchMode);
    final showFuzzy =
        !_smartSearchUsable(semanticAvailability) ||
        (_showsSavedSearch && current == _ModeChoice.fuzzy);
    // עד שהמעבר של [_leaveHiddenFuzzy] מגיע ל-bloc.
    if (!showFuzzy && current == _ModeChoice.fuzzy) current = _ModeChoice.exact;

    return AppSegmentedControl<_ModeChoice>(
      expandToFillWidth: true,
      twoRowsWhenClipped: true,
      currentValue: current,
      options: [
        for (final choice in _ModeChoice.values)
          if ((choice != _ModeChoice.semantic || semanticVisible) &&
              (choice != _ModeChoice.fuzzy || showFuzzy))
            SegmentOption(
              value: choice,
              label: context.settingsText(choice.label),
              shortLabel: switch (choice.narrowLabel) {
                final short? => context.settingsText(short),
                null => null,
              },
              icon: choice.icon,
              tooltip: _modeTooltip(choice),
              labelKey: choice == _ModeChoice.semantic
                  ? const ValueKey('search-dialog-semantic-mode')
                  : null,
            ),
      ],
      onChanged: _onModeChoice,
    );
  }

  String _modeTooltip(_ModeChoice choice) {
    final mode = choice.mode;
    if (mode != null) return context.settingsText(mode.tooltip);
    final name = context.settingsText(kSemanticSearchModeLabel);
    final description = context.settingsText(
      'מוצא קטעים שעוסקים בעניין שתיארתם, גם כשהמילים שונות.',
    );
    return '$name\n$description';
  }

  void _onModeChoice(_ModeChoice choice) {
    _cancelPendingSemanticSubmit();
    final mode = choice.mode;
    if (widget.semanticBook == null) {
      SearchDefaults.rememberSessionSemantic(
        mode == null,
        scope: _defaultsScope,
      );
    }
    if (mode == null) {
      if (!_semanticIncludeLexical && widget.semanticBook == null) {
        _semanticBloc?.add(const SemanticCoveredBooksRequested());
      }
      setState(() => _semanticSelected = true);
    } else {
      _semanticSelected = false;
      _historySemanticSearch = null;
      final oldConfig = _searchTab.searchBloc.state.configuration;
      _searchTab.searchBloc.add(
        !_usesStagedSubmit
            ? SetSearchMode(mode)
            : SetSearchModeWithoutSearch(mode),
      );
      _swapPreferencesForModeChange(oldConfig, mode);
      setState(() => _moreOptionsExpanded = null);
    }
    _searchTab.searchFieldFocusNode.requestFocus();
  }

  /// כפתור היסטוריית החיפושים שבסוף שדה החיפוש.
  Widget _buildHistoryButton() {
    final colorScheme = Theme.of(context).colorScheme;
    final screenWidth = MediaQuery.sizeOf(context).width;
    const menuWidth = 360.0, fullWidthBelow = 420.0, margin = 24.0;
    final historyMenuWidth = screenWidth < fullWidthBelow
        ? screenWidth - 2 * margin
        : menuWidth;
    return MenuAnchor(
      controller: _historyMenuController,
      // הכפתור בקצה הסיום של השדה: הקצה הרחוק של התפריט מיושר לקצה הכפתור
      // והתפריט נפתח לכיוון השדה, ולא בורח אל מחוץ לדיאלוג. ב-RTL המיקום
      // הוא קצה הכפתור פחות רוחב התפריט, ולכן ההיסט שלילי ברוחבו.
      alignmentOffset: Offset(-historyMenuWidth, AppTokens.spaceXS),
      style: MenuStyle(
        alignment: AlignmentDirectional.bottomEnd,
        padding: const WidgetStatePropertyAll(EdgeInsets.zero),
        backgroundColor: WidgetStatePropertyAll(
          colorScheme.surfaceContainerHigh,
        ),
        shape: WidgetStatePropertyAll(
          RoundedRectangleBorder(
            borderRadius: AppTokens.borderRadiusAll,
            side: BorderSide(
              color:
                  AppSurfaces.regionBorder(context) ??
                  colorScheme.outlineVariant,
            ),
          ),
        ),
      ),
      menuChildren: [
        SizedBox(width: historyMenuWidth, child: _buildHistoryDropdown()),
      ],
      builder: (context, controller, _) => OtzariaSearchAction.icon(
        iconData: controller.isOpen
            ? FluentIcons.chevron_up_24_regular
            : FluentIcons.history_24_regular,
        tooltip: context.settingsText('היסטוריית חיפושים'),
        onPressed: () =>
            controller.isOpen ? controller.close() : controller.open(),
      ),
    );
  }

  Widget _buildQueryField({
    required List<Widget> trailingActions,
    required EdgeInsetsGeometry padding,
  }) => EnhancedSearchField(
    key: AppWindowKeys.of(context).enhancedSearchField,
    tab: _searchTab,
    onSubmit: _performSearch,
    padding: padding,
    trailingAction: Row(
      mainAxisSize: MainAxisSize.min,
      children: trailingActions,
    ),
    pluginInvocationContext: () => _query.pluginInvocationContext(
      library: _library,
      scopeSelection: _scopeSelection,
      pluginSelections: _allPluginSearchSelections(),
    ),
    // חיפוש שנעול לספר מחפש בו, ולא בהיקף שנבחר לחיפוש בספרייה.
    pluginPlace: switch (_semanticBookFacet) {
      final facet? => PluginFilterSearchScope(
        [facet],
        library: context.read<LibraryBloc?>()?.state.loadedLibrary,
      ),
      null => _hasScopeFilter ? _pluginSearchScope : null,
    },
  );

  /// בתוך ספר: שדה החיפוש, ומתחתיו פקדי המרווח.
  Widget _buildQueryRow(SearchState state) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _buildQueryField(
          padding: const EdgeInsets.all(8),
          trailingActions: [
            _buildResetFilterButton(state),
            _buildHistoryButton(),
          ],
        ),
        const SizedBox(height: 8),
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: FuzzyDistance(
            tab: _searchTab,
            inputFocusNotifier: _advancedControlsHasFocus,
            triggerSearch: !_usesStagedSubmit,
          ),
        ),
      ],
    );
  }

  /// מסגרת אחידה לאזורי האפשרויות של המצבים השונים.
  Widget _optionsCard({required Widget child}) {
    return Container(
      width: double.infinity,
      padding: AppDensity.of(context).cardPadding,
      decoration: BoxDecoration(
        color: AppSurfaces.card(context),
        borderRadius: AppTokens.borderRadiusAll,
        border: Border.all(color: Theme.of(context).colorScheme.outlineVariant),
      ),
      child: child,
    );
  }

  /// בתוך ספר: אפשרויות המילה השכיחות (רגיל) או עורך המילים (מתקדם). במקורב
  /// פקד המרחק שבשורת השאילתה מספיק.
  Widget? _buildModeContent(SearchState state) {
    final controls = switch (state.configuration.searchMode) {
      SearchMode.exact => _buildExactOptionsRow(
        const {},
        _primaryExactOptionKeys,
      ),
      SearchMode.advanced => _optionsCard(
        child: AdvancedSearchControls(
          tab: _searchTab,
          onEmptySubmit: _performSearch,
          inputFocusNotifier: _advancedControlsHasFocus,
          supportsVocalized: _supportsVocalizedSearch,
          supportsCategorySyntax: true,
        ),
      ),
      SearchMode.fuzzy => null,
    };
    if (controls == null) return null;
    return KeyedSubtree(
      key: const ValueKey('search-mode-controls'),
      child: controls,
    );
  }

  /// בתוך ספר: אפשרויות נדירות של החיפוש הרגיל, מקופלות תחת "אפשרויות
  /// נוספות". המקטע נפתח מעצמו כשיש בו הגדרה פעילה, כדי שלא תוסתר.
  Widget? _buildMoreOptions(SearchState state) {
    if (state.configuration.searchMode != SearchMode.exact) return null;
    final keys = SearchQueryBuilder.exactWordOptionKeys
        .where((key) => !_primaryExactOptionKeys.contains(key))
        .toList();
    // סדר המילים פעיל כשהוא שונה מברירת המחדל שאיתה נפתח החיפוש.
    final expanded =
        _moreOptionsExpanded ??
        (keys.any((key) => _searchTab.globalSearchOptions[key] ?? false) ||
            state.anyOrder !=
                SearchDefaults.loadAnyOrderDefault(scope: _defaultsScope));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: ActionButton.ghost(
            key: const ValueKey('search-dialog-more-options'),
            text: context.settingsText('אפשרויות נוספות'),
            icon: expanded
                ? FluentIcons.chevron_up_24_regular
                : FluentIcons.chevron_down_24_regular,
            onPressed: () => setState(() => _moreOptionsExpanded = !expanded),
          ),
        ),
        if (expanded) ...[
          const SizedBox(height: 8),
          _buildExactOptionsRow(
            const {},
            keys,
            trailing: [_buildWordOrderChip(state)],
          ),
        ],
      ],
    );
  }

  // ── החלונית ─────────────────────────────────────────────────────────

  /// החלק הקבוע: בורר המצב ושדה החיפוש.
  Widget _buildPanelTop(
    SearchState state,
    SemanticAvailability? availability, {
    required bool semanticActive,
  }) {
    final canType =
        !semanticActive ||
        SemanticModeNotices.canSearch(
          availability!,
          debug: widget.semanticDebugPreview,
        );
    final density = AppDensity.of(context);
    return Padding(
      key: _panelTopKey,
      padding: EdgeInsets.fromLTRB(
        density.panelPadding,
        density.spacing(AppTokens.spaceSM),
        density.panelPadding,
        density.spacing(AppTokens.spaceXS),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _buildIndexWarning(),
          if (_editedSemanticTab?.lockedBookFacet == null)
            _buildModeSelector(context, state, availability),
          if (canType) ...[
            SizedBox(height: density.spacing(AppTokens.spaceSMD)),
            if (semanticActive)
              _buildSemanticQueryField()
            else
              _buildQueryField(
                padding: EdgeInsets.zero,
                trailingActions: [_buildHistoryButton()],
              ),
          ],
        ],
      ),
    );
  }

  List<Widget> _buildPanelBody(
    SearchState state,
    SemanticAvailability? availability, {
    required bool semanticActive,
  }) {
    if (semanticActive) {
      return [
        _buildModeHint(_ModeChoice.semantic),
        SizedBox(height: AppDensity.of(context).spacing(AppTokens.spaceSM)),
        _buildSemanticNotices(availability!),
        if (SemanticModeNotices.canSearch(
          availability,
          debug: widget.semanticDebugPreview,
        )) ...[
          if (_hasScopeFilter) _buildScopeSection(),
          SemanticPanelOptions(
            includeLexical: _semanticIncludeLexical,
            onIncludeLexicalChanged: _setSemanticIncludeLexical,
            groupIdenticalText: _semanticGroupIdentical,
            onGroupIdenticalTextChanged: _setSemanticGroupIdentical,
            order: _semanticOrder,
            onOrderChanged: _setSemanticOrder,
            suggestsNarrowing:
                _hasScopeFilter && isWholeLibraryScope(_scopeSelection),
          ),
        ],
      ];
    }
    final mode = state.configuration.searchMode;
    final pluginItems = _visiblePluginItems(mode);
    return [
      _buildModeHint(_ModeChoice.of(mode)),
      if (_hasScopeFilter) _buildScopeSection(),
      _buildProximitySection(state),
      if (mode == SearchMode.exact)
        SearchPanelSection(
          key: const ValueKey('search-mode-controls'),
          title: context.settingsText('צורות המילה'),
          children: [
            SearchChipGroup(
              children: [
                for (final key in SearchQueryBuilder.exactWordOptionKeys)
                  _buildExactOption(key, _disabledSearchOptionIds(state)),
              ],
            ),
          ],
        ),
      if (mode == SearchMode.advanced) ...[
        SearchWordOptionsSection(
          key: const ValueKey('search-mode-controls'),
          title: context.settingsText('צורות המילה'),
          words: _words,
          generalSpacing: state.distance,
          spacingEnabled: _limitsDistance(state),
          inputFocus: _advancedControlsHasFocus,
          onSubmit: _performSearch,
          disabledOptionIds: _disabledSearchOptionIds(state),
          trailing: [
            SearchSwitchRow(
              key: const ValueKey('search-saved-alternatives'),
              title: context.settingsText('חלופות שמורות'),
              subtitle: context.settingsText(
                'מוסיף את המילים החילופיות ששמרתם בעבר',
              ),
              value: _searchTab.useSavedAlternatives,
              onChanged: (value) =>
                  setState(() => _searchTab.useSavedAlternatives = value),
            ),
          ],
        ),
        _buildExclusionSection(),
      ],
      if (pluginItems.isNotEmpty)
        SearchPanelSection(
          title: context.settingsText('מתוספים'),
          children: [
            SearchChipGroup(children: _buildPluginSearchChips(pluginItems)),
          ],
        ),
    ];
  }

  Widget _buildModeHint(_ModeChoice choice) {
    final theme = Theme.of(context);
    return Text(
      context.settingsText(choice.hint),
      style: theme.textTheme.bodySmall?.copyWith(
        color: theme.colorScheme.onSurfaceVariant,
      ),
    );
  }

  Widget _buildScopeSection() => SearchPanelSection(
    title: context.settingsText('איפה לחפש'),
    children: [
      Focus(
        focusNode: _scopeRowFocus,
        canRequestFocus: false,
        skipTraversal: true,
        child: Semantics(
          button: true,
          child: SearchPanelRow(
            key: const ValueKey('search-scope-row'),
            icon: FluentIcons.library_24_regular,
            title: context.settingsText('ספרים'),
            trailing: SearchPanelValue(
              searchScopeSummary(
                context,
                _scopeSelection,
                library: context.read<LibraryBloc?>()?.state.loadedLibrary,
              ),
            ),
            onTap: _openScopeMenu,
          ),
        ),
      ),
    ],
  );

  void _openScopeMenu() {
    _historyMenuController.close();
    _defaultsMenuController.close();
    _scopeRowRect = _measureScopeRow();
    setState(() => _scopeMenuOpen = true);
  }

  Rect _measureScopeRow() {
    final row = _scopeRowFocus.context!.findRenderObject()! as RenderBox;
    return MatrixUtils.transformRect(
      row.getTransformTo(_panelStackKey.currentContext!.findRenderObject()),
      Offset.zero & row.size,
    );
  }

  /// הרשימה הפתוחה עוברת עם השורה כשהצפיפות או גודל החלונית משתנים.
  void _followScopeRow() {
    if (!_scopeMenuOpen) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scopeMenuOpen || _scopeRowFocus.context == null) return;
      final rect = _measureScopeRow();
      if (rect != _scopeRowRect) setState(() => _scopeRowRect = rect);
    });
  }

  void _closeScopeMenu() {
    setState(() => _scopeMenuOpen = false);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!SidePanelScope.isSurfaceActive(context)) return;
      // במכשיר נייד המקלדת הייתה קופצת בלי שביקשו להקליד.
      if (DeviceChrome.isMobile) {
        _scopeRowFocus.descendants
            .where((node) => node.canRequestFocus)
            .firstOrNull
            ?.requestFocus();
      } else {
        _searchTab.searchFieldFocusNode.requestFocus();
      }
    });
  }

  /// האם מגבלת המרחק וסדר המילים חלים: לא כשדי בחלק מהמילים, ולא בטווח של
  /// פסקה או כותרת.
  static bool _limitsDistance(SearchState state) =>
      state.configuration.searchMode != SearchMode.advanced ||
      (state.wordMatchMode == WordMatchMode.all &&
          state.proximityScope == SearchScope.wordDistance);

  Widget _buildProximitySection(SearchState state) => ListenableBuilder(
    listenable: _searchTab.spacingValuesChanged,
    builder: (context, _) {
      final mode = state.configuration.searchMode;
      final isFuzzy = mode == SearchMode.fuzzy;
      final isAdvanced = mode == SearchMode.advanced;
      final hasSpecialSpacing =
          isAdvanced &&
          SearchQueryBuilder.hasCustomSpacing(_searchTab.spacingValues);
      return SearchPanelSection(
        title: context.settingsText('איך לחפש'),
        children: [
          if (isAdvanced) ..._buildMatchPolicyRows(state),
          if (_limitsDistance(state)) ...[
            SearchStepperRow(
              key: ValueKey('search-distance-${mode.name}'),
              title: context.settingsText(
                isFuzzy ? 'מרחק חיפוש' : 'מרווח בין המילים',
              ),
              subtitle: context.settingsText(
                isFuzzy
                    ? 'כמה אותיות מותר שיהיו שונות בכל מילה'
                    : hasSpecialSpacing
                    ? 'למילים שאין להן מרווח מיוחד'
                    : 'כמה מילים מותר שיהיו ביניהן',
              ),
              value: state.distance,
              min: 0,
              // תוספים יכולים לקבוע ערכים מעל הטווח הרגיל.
              max: isFuzzy ? kMaxFuzzyDistance : max(30, state.distance),
              onChanged: (value) => _searchTab.searchBloc.add(
                _usesStagedSubmit
                    ? UpdateDistanceWithoutSearch(value)
                    : UpdateDistance(value),
              ),
            ),
            if (!isFuzzy)
              SearchSwitchRow(
                key: const ValueKey('search-word-order'),
                title: context.settingsText('לפי הסדר שהוקלד'),
                subtitle: hasSpecialSpacing
                    ? context.settingsText('תמיד פעיל כשיש מרווח מיוחד')
                    : state.anyOrder
                    ? context.settingsText('כרגע: בכל סדר')
                    : null,
                enabled: !hasSpecialSpacing,
                value: hasSpecialSpacing || !state.anyOrder,
                onChanged: _setWordOrder,
              ),
          ],
        ],
      );
    },
  );

  List<Widget> _buildMatchPolicyRows(SearchState state) {
    void updateMatch(WordMatchMode mode, {int? count}) =>
        _searchTab.searchBloc.add(
          _usesStagedSubmit
              ? UpdateWordMatchModeWithoutSearch(mode, count: count)
              : UpdateWordMatchMode(mode, count: count),
        );
    return [
      SearchChoiceRow<SearchScope>(
        key: const ValueKey('search-proximity-scope'),
        title: context.settingsText('המילים נמצאות'),
        value: state.proximityScope,
        choices: [
          for (final (scope, label, description) in const [
            (
              SearchScope.wordDistance,
              'במרווח מוגדר',
              'עם מגבלת מילים ביניהן',
            ),
            (SearchScope.sameParagraph, 'באותה פסקה', 'בכל סדר ובכל מרחק'),
            (SearchScope.sameSection, 'תחת אותה כותרת', 'גם בפסקאות שונות'),
          ])
            SearchChoice(
              scope,
              context.settingsText(label),
              context.settingsText(description),
            ),
        ],
        onSelected: (scope) {
          _searchTab.searchBloc.add(UpdateProximityScopeWithoutSearch(scope));
          if (!_usesStagedSubmit) {
            _searchTab.searchBloc.add(const RerunSearch());
          }
        },
      ),
      SearchChoiceRow<WordMatchMode>(
        key: const ValueKey('search-word-match'),
        title: context.settingsText('צריך למצוא'),
        value: state.wordMatchMode,
        choices: [
          for (final (mode, label, description) in const [
            (WordMatchMode.all, 'כל המילים', 'כולן חייבות להופיע'),
            (WordMatchMode.anyWord, 'מילה אחת לפחות', 'די באחת מהן'),
            (WordMatchMode.mostWords, 'רוב המילים', 'יותר ממחצית'),
            (
              WordMatchMode.atLeast,
              'מספר מזערי',
              'לפחות מספר המילים שתבחרו',
            ),
          ])
            SearchChoice(
              mode,
              context.settingsText(label),
              context.settingsText(description),
            ),
        ],
        onSelected: updateMatch,
      ),
      if (state.wordMatchMode == WordMatchMode.atLeast)
        SearchStepperRow(
          key: const ValueKey('search-word-match-count'),
          title: context.settingsText('מספר המילים'),
          value: state.wordMatchCount,
          min: 1,
          max: max(30, state.wordMatchCount),
          onChanged: (count) =>
              updateMatch(WordMatchMode.atLeast, count: count),
        ),
    ];
  }

  /// "בלי המילים": תוצאות שמכילות אותן אינן מוצגות (מצב מתקדם בלבד).
  Widget _buildExclusionSection() => ListenableBuilder(
    listenable: _negativeWords.changes,
    builder: (context, _) {
      final hasWords = _negativeWords.words.isNotEmpty;
      final expanded =
          hasWords &&
          (_negativeOptionsExpanded ??
              (_negativeWords.hasAnyCustomization ||
                  _negativeWords.sharedOptions.containsValue(true)));
      return SearchWordOptionsSection(
        title: context.settingsText('בלי המילים'),
        words: _negativeWords,
        generalSpacing: 0,
        inputFocus: _advancedControlsHasFocus,
        onSubmit: _performSearch,
        showsEditor: expanded,
        leading: [
          Padding(
            padding: EdgeInsets.symmetric(
              horizontal: AppDensity.of(context).spacing(AppTokens.spaceSMD),
              vertical: AppDensity.of(context).spacing(AppTokens.spaceSM),
            ),
            child: RtlTextField(
              key: const ValueKey('search-exclusion-field'),
              controller: _searchTab.negativeQueryController,
              decoration: InputDecoration(
                isDense: true,
                hintText: context.settingsText(
                  'תוצאות עם המילים האלה לא יופיעו',
                ),
                prefixIcon: const Icon(FluentIcons.subtract_24_regular),
                suffixIcon: OtzariaSearchClearButton(
                  controller: _searchTab.negativeQueryController,
                ),
              ),
              onSubmitted: (_) => _performSearch(),
            ),
          ),
          if (hasWords)
            Semantics(
              button: true,
              expanded: expanded,
              child: SearchPanelRow(
                key: const ValueKey('search-exclusion-options'),
                title: context.settingsText('צורות המילה בהחרגה'),
                trailing: Icon(
                  expanded
                      ? FluentIcons.chevron_up_16_regular
                      : FluentIcons.chevron_down_16_regular,
                  size: AppTokens.iconSM,
                ),
                onTap: () =>
                    setState(() => _negativeOptionsExpanded = !expanded),
              ),
            ),
        ],
      );
    },
  );

  Widget _buildPanelFooter() => _withSearchState(
    (state, availability) => Wrap(
      alignment: WrapAlignment.spaceBetween,
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: AppTokens.spaceSM,
      runSpacing: AppTokens.spaceXS,
      children: [
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            _buildDefaultsMenu(
              state,
              semanticActive: _isSemanticActive,
            ),
            ListenableBuilder(
              listenable: Listenable.merge([
                _words.changes,
                _negativeWords.changes,
              ]),
              builder: (context, _) => _differsFromDefaults(state)
                  ? ActionButton.ghost(
                      key: const ValueKey('search-dialog-reset-filter'),
                      text: context.settingsText('איפוס'),
                      tooltip: context.settingsText('איפוס חיפוש'),
                      onPressed: () => _resetSearch(state),
                    )
                  : const SizedBox.shrink(),
            ),
          ],
        ),
        Wrap(
          alignment: WrapAlignment.end,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: AppTokens.spaceXS,
          runSpacing: AppTokens.spaceXS,
          children: [
            if (widget.editTab != null &&
                SidePanelScope.maybeOf(context) != null)
              ActionButton.ghost(
                key: const ValueKey('search-dialog-new-search'),
                text: context.settingsText('חיפוש חדש'),
                onPressed: () => SidePanelsController.of(context).openSearch(),
              ),
            _buildSubmit(),
          ],
        ),
      ],
    ),
  );

  Widget _buildPanel() {
    return Material(
      type: MaterialType.transparency,
      child: Stack(
        key: _panelStackKey,
        children: [
          ExcludeFocus(
            excluding: _scopeMenuOpen,
            child: ExcludeSemantics(
              excluding: _scopeMenuOpen,
              child: SidePanelFrame(
                surfaceKey: TourTargetKeys.of(context).searchDialog,
                icon: OtzariaIcons.search_24_regular,
                title: _title(),
                subtitle: context.settingsText('בתוך הטקסט של כל הספרים'),
                footer: _buildPanelFooter(),
                child: _IndexMissingGate(
                  missingBuilder: (state) => Center(
                    child: SingleChildScrollView(
                      child: _buildIndexMissingState(state),
                    ),
                  ),
                  child: _withSearchState(_buildPanelContent),
                ),
              ),
            ),
          ),
          if (_scopeMenuOpen) ...[
            Positioned.fill(
              child: ModalBarrier(
                key: const ValueKey('search-scope-barrier'),
                onDismiss: _closeScopeMenu,
                semanticsLabel: MaterialLocalizations.of(
                  context,
                ).menuDismissLabel,
              ),
            ),
            Positioned.fill(
              child: CustomSingleChildLayout(
                delegate: SearchScopeMenuLayout(
                  row: _scopeRowRect,
                  textDirection: Directionality.of(context),
                ),
                child: Material(
                  color: Theme.of(context).colorScheme.surfaceContainerHigh,
                  elevation: AppTokens.elevation2,
                  shadowColor: AppShadows.color(Theme.of(context).colorScheme),
                  shape: RoundedRectangleBorder(
                    borderRadius: AppTokens.borderRadiusAll,
                    side: BorderSide(
                      color:
                          AppSurfaces.regionBorder(context) ??
                          Theme.of(context).colorScheme.outlineVariant,
                    ),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: _withSearchState(
                    (state, _) => SearchScopeMenu(
                      selected: _scopeSelection,
                      onChanged: _onScopeChanged,
                      onClose: _closeScopeMenu,
                      officialBooksOnly:
                          _isSemanticActive && !_semanticIncludeLexical,
                      coveredFilePaths:
                          _semanticBloc?.state.coveredBookFilePaths,
                      excludeUserBooks:
                          !IndexUpdateMode.readStored().indexesPersonalBooks,
                    ),
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildPanelContent(
    SearchState state,
    SemanticAvailability? availability,
  ) {
    final semanticActive = _isSemanticActive;
    final top = _buildPanelTop(
      state,
      availability,
      semanticActive: semanticActive,
    );
    final body = _buildPanelBody(
      state,
      availability,
      semanticActive: semanticActive,
    );
    final density = AppDensity.of(context);
    final bodyPadding = EdgeInsets.fromLTRB(
      density.panelPadding,
      density.spacing(AppTokens.spaceXS),
      density.panelPadding,
      density.panelPadding,
    );
    return LayoutBuilder(
      builder: (context, constraints) {
        _followScopeRow();
        final pinned = constraints.maxHeight >= _minPinnedQueryHeight;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (pinned) top,
            Expanded(
              child: ScrollEdgeShadow(
                child: RevealFocusOnResize(
                  child: SingleChildScrollView(
                    // מצב אחר מתחיל מראש הרשימה.
                    key: PageStorageKey(
                      'search-panel-${semanticActive ? 'semantic' : state.configuration.searchMode.name}',
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (!pinned) top,
                        Padding(
                          padding: bodyPadding,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: body,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }

  String _pluginSelectionKey(String pluginId, String itemId) =>
      '$pluginId/$itemId';

  bool _pluginSelectionValue(String pluginId, PluginSearchDialogItem item) {
    final key = _pluginSelectionKey(pluginId, item.id);
    return PluginSearchSelectionPreferences.resolveSelection(
      item,
      tabValue: _pluginSearchSelections[key],
      persistedValue: _persistedPluginSelections[key],
    );
  }

  Map<String, bool> _allPluginSearchSelections() {
    final selections = Map<String, bool>.from(_pluginSearchSelections);
    for (final record in _pluginSearchDialogRegistry.getAll()) {
      selections.putIfAbsent(
        _pluginSelectionKey(record.$1, record.$2.id),
        () => _pluginSelectionValue(record.$1, record.$2),
      );
    }
    return selections;
  }

  Set<String> _disabledSearchOptionIds(SearchState state) {
    if (_inBook) return const {};
    final mode = state.configuration.searchMode;
    final scope = _pluginSearchScope;
    return {
      for (final record in _pluginSearchDialogRegistry.getAll())
        if (record.$2.isVisibleIn(mode, scope) &&
            _pluginSelectionValue(record.$1, record.$2))
          ...record.$2.disabledOptionsFor(mode),
    };
  }

  void _updatePluginSearchSelection(
    String pluginId,
    PluginSearchDialogItem item,
    bool value,
  ) {
    final key = _pluginSelectionKey(pluginId, item.id);
    setState(() {
      _pluginSearchSelections[key] = value;
    });
    final persisted = PluginSearchSelectionPreferences.persistedAfterChange(
      _persistedPluginSelections,
      key,
      item,
      value,
    );
    if (persisted != null) {
      _persistedPluginSelections = persisted;
      PluginSearchSelectionPreferences.save(persisted);
    }
    _searchTab.searchBloc.add(
      UpdatePluginSearchSelectionsWithoutSearch(_allPluginSearchSelections()),
    );
  }

  List<(String, PluginSearchDialogItem)> _visiblePluginItems(SearchMode mode) {
    if (_inBook) return const [];
    final scope = _pluginSearchScope;
    return _pluginSearchDialogRegistry
        .getAll()
        .where((record) => record.$2.isVisibleIn(mode, scope))
        .toList();
  }

  /// פריטי התוסף בשפה של שאר האפשרויות: תיבה היא FilterChip ומתג הוא
  /// AppTogglePill, כמו במצב המתקדם (q10 Q8e).
  List<Widget> _buildPluginSearchChips(
    List<(String, PluginSearchDialogItem)> visibleItems,
  ) {
    return [
      for (final (pluginId, item) in visibleItems)
        if (item.isSwitch)
          AppTogglePill(
            key: ValueKey('plugin-search-dialog-$pluginId-${item.id}'),
            label: item.title,
            value: _pluginSelectionValue(pluginId, item),
            onChanged: (value) =>
                _updatePluginSearchSelection(pluginId, item, value),
          )
        else
          FilterChip(
            key: ValueKey('plugin-search-dialog-$pluginId-${item.id}'),
            label: Text(item.title),
            visualDensity: VisualDensity.compact,
            showCheckmark: false,
            selected: _pluginSelectionValue(pluginId, item),
            onSelected: (value) =>
                _updatePluginSearchSelection(pluginId, item, value),
          ),
    ];
  }

  /// נבנה מחדש עם מצב החיפוש, זמינות החיפוש החכם ורשימת שורות התוספים.
  Widget _withSearchState(
    Widget Function(SearchState state, SemanticAvailability? availability)
    builder,
  ) => ListenableBuilder(
    listenable: _pluginSearchDialogRegistry,
    builder: (context, _) => BlocBuilder<SearchBloc, SearchState>(
      builder: (context, state) => _withSemanticAvailability(
        (availability) => builder(state, availability),
      ),
    ),
  );

  Widget _buildFooter() {
    return Padding(
      padding: const EdgeInsetsDirectional.fromSTEB(16, 10, 24, 14),
      child: Row(
        children: [
          _withSearchState(
            (state, _) =>
                _buildDefaultsMenu(state, semanticActive: _isSemanticActive),
          ),
          const Spacer(),
          _buildSubmit(),
        ],
      ),
    );
  }

  Widget _buildSubmit() {
    final provider = TantivyDataProvider.instance;
    return ListenableBuilder(
      listenable: Listenable.merge([
        provider.isInitialized,
        provider.indexResetFailed,
        provider.indexedBooksAvailabilityChanges,
      ]),
      builder: (context, _) => _withSemanticAvailability(
        (availability) => _buildSearchButton(
          blocked: isSearchBlockedByMissingIndex(
            providerInitialized: provider.isInitialized.value,
          ),
          semanticBlocked:
              (_lockedSemanticBookFacet != null || _isSemanticActive) &&
              (availability == null ||
                  !canRunSemanticSearch(
                    availability,
                    debug: widget.semanticDebugPreview,
                  )),
        ),
      ),
    );
  }

  Widget _buildSearchButton({
    required bool blocked,
    required bool semanticBlocked,
  }) {
    return Tooltip(
      message: blocked
          ? context.settingsText(
              'אינדקס לא קיים, לא ניתן לבצע חיפוש זה ללא אינדקס',
            )
          : context.settingsText('חפש'),
      child: ActionButton.recommended(
        key: const ValueKey('search-dialog-submit'),
        text: widget.editTab != null
            ? context.settingsText('עדכון החיפוש')
            : context.settingsText('חפש'),
        icon: OtzariaIcons.search_24_regular,
        isLoading: _pendingCoverageQuery != null,
        onPressed: blocked || semanticBlocked ? null : _performSearch,
      ),
    );
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent || _scopeMenuOpen) return KeyEventResult.ignored;
    // Enter מגיש חיפוש רק כשהפוקוס בשדה חד־שורתי או שאין רכיב שמגיב לו;
    // על כפתור ממוקד (נקה, היסטוריה, מתג) הוא מפעיל אותו (DD-08).
    if (event.logicalKey == LogicalKeyboardKey.enter ||
        event.logicalKey == LogicalKeyboardKey.numpadEnter) {
      // אם הפוקוס בתוך אפשרויות מתקדמות - תן לשדה לטפל
      if (_advancedControlsHasFocus.value) return KeyEventResult.ignored;
      final focused = FocusManager.instance.primaryFocus?.context;
      // שדה החיפוש החכם גבוה, אבל גם בו Enter מגיש.
      if (!_searchTab.searchFieldFocusNode.hasPrimaryFocus &&
          focused != null &&
          DialogKeyboardNavigator.focusedControlOwnsEnter(focused)) {
        return KeyEventResult.ignored;
      }
      _performSearch();
      return KeyEventResult.handled;
    }
    // התפריטים נפתחים בלי להזיז את הפוקוס מהשדה, ולכן Escape מגיע לכאן
    // ולא לתפריט — סוגרים קודם תפריט פתוח, ורק אחר כך את הדיאלוג.
    if (event.logicalKey == LogicalKeyboardKey.escape) {
      for (final menu in [_historyMenuController, _defaultsMenuController]) {
        if (menu.isOpen) {
          menu.close();
          return KeyEventResult.handled;
        }
      }
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    context.select((LibraryBloc? bloc) => bloc?.state.loadedLibrary);
    return BlocProvider.value(
      value: _searchTab.searchBloc,
      child: _inBook
          ? _buildInBookDialog()
          : FocusScope(onKeyEvent: _onKey, child: _buildPanel()),
    );
  }

  Widget _buildInBookDialog() {
    final screenHeight = MediaQuery.sizeOf(context).height;
    // גובה קבוע: פתיחת "אפשרויות נוספות" או מעבר מצב לא מקפיצים את החלון.
    final dialogHeight = screenHeight < _fillWindowBelowHeight
        ? screenHeight - 24
        : (screenHeight * 0.84).clamp(500.0, 720.0);
    return AppDialogFrame(
      icon: OtzariaIcons.search_24_regular,
      title: _title(),
      subtitle: context.settingsText('בחר שאילתה וסוג חיפוש'),
      subtitleMaxLines: 1,
      fitTitle: true,
      size: AppDialogSize.large,
      height: dialogHeight,
      padding: EdgeInsets.zero,
      backgroundColor: AppSurfaces.panelBackground(context),
      child: FocusScope(
        onKeyEvent: _onKey,
        child: SizedBox.expand(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: _IndexMissingGate(
                  missingBuilder: _buildIndexMissingState,
                  child: _withSearchState(_buildInBookContent),
                ),
              ),
              const Divider(height: 1),
              _buildFooter(),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildInBookContent(
    SearchState state,
    SemanticAvailability? availability,
  ) {
    final semanticActive = _isSemanticActive;
    final modeContent = semanticActive ? null : _buildModeContent(state);
    final moreOptions = semanticActive ? null : _buildMoreOptions(state);
    return SingleChildScrollView(
      padding: EdgeInsets.symmetric(
        horizontal: WindowClass.of(context).isCompact ? 16.0 : 24.0,
        vertical: 8,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _buildIndexWarning(),
          _buildModeSelector(context, state, availability),
          const SizedBox(height: 12),
          if (semanticActive)
            _buildInBookSemantic(availability!)
          else
            _buildQueryRow(state),
          if (modeContent != null) ...[
            const SizedBox(height: 12),
            modeContent,
          ],
          if (moreOptions != null) ...[
            const SizedBox(height: 4),
            moreOptions,
          ],
        ],
      ),
    );
  }
}

/// מציג את [missingBuilder] במקום [child] כל עוד אין אינדקס חיפוש; מתעדכן
/// גם כשהאינדוקס מסתיים (רשימת הספרים המאונדקסים אינה ניתנת להאזנה).
class _IndexMissingGate extends StatelessWidget {
  const _IndexMissingGate({required this.missingBuilder, required this.child});

  final Widget Function(IndexingState state) missingBuilder;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final provider = TantivyDataProvider.instance;
    return ListenableBuilder(
      listenable: Listenable.merge([
        provider.isInitialized,
        provider.indexResetFailed,
        provider.indexedBooksAvailabilityChanges,
      ]),
      builder: (context, _) => BlocBuilder<IndexingBloc, IndexingState>(
        buildWhen: IndexingInProgress.bookProgressChanged,
        builder: (context, state) =>
            isSearchBlockedByMissingIndex(
              providerInitialized: provider.isInitialized.value,
            )
            ? missingBuilder(state)
            : child,
      ),
    );
  }
}

/// [SubmenuButton] שתת־התפריט שלו לא מכסה את השורה שפתחה אותו.
///
/// תפריט ברירות המחדל נפתח מכפתור בתחתית הדיאלוג, ולכן השורה שפותחת את תת־
/// התפריט קרובה לתחתית החלון. ב-`_MenuLayout._positionChild` (menu_anchor.dart)
/// Flutter מיישר את ראש תת־התפריט לראש השורה. כשאין מקום מתחת הוא מעביר את
/// כולו אל מעל השורה, באלכסון ממנה. וכשאין מקום לא משמאל ולא מימין הוא דוחף
/// אותו לקצה החלון, על השורה עצמה.
///
/// לכן מודדים מראש עותק נסתר של תת־התפריט, כבר כשהתפריט הראשי נפתח, וקובעים
/// את המיקום דרך [SubmenuButton.alignmentOffset] (API ציבורי), עוד לפני
/// שתת־התפריט מוצג:
/// - יש מקום בצד: תחתית תת־התפריט בגובה תחתית השורה, והוא גדל כלפי מעלה.
/// - אין מקום בצד: תת־התפריט צמוד מעל השורה, מיושר לקצה ההתחלה שלה. כך העכבר
///   עולה מהשורה ישר אל תוכו, בלי לעבור על שורה אחרת שהייתה סוגרת אותו.
///   אם גם מעל השורה אין מספיק מקום, הלוח מוגבל לגובה שיש ונגלל.
///
/// ההתנהגות במקלדת וב-Esc נשארת של [SubmenuButton] עצמו.
class _BottomAlignedSubmenuButton extends StatefulWidget {
  const _BottomAlignedSubmenuButton({
    required this.menuChildren,
    required this.child,
    this.leadingIcon,
  });

  final List<Widget> menuChildren;
  final Widget child;
  final Widget? leadingIcon;

  @override
  State<_BottomAlignedSubmenuButton> createState() =>
      _BottomAlignedSubmenuButtonState();
}

class _BottomAlignedSubmenuButtonState
    extends State<_BottomAlignedSubmenuButton> {
  final _measureKey = GlobalKey();
  Offset _offset = Offset.zero;

  /// תקרת הגובה של הלוח כשהוא מעל השורה ואין לו מספיק מקום. null = בלי.
  double? _maxHeight;

  @override
  void initState() {
    super.initState();
    // התפריט הראשי נבנה עכשיו. אחרי הפריים הראשון שלו השורה והעותק הנסתר
    // כבר פרוסים, ואפשר לחשב.
    _scheduleAlign();
  }

  void _scheduleAlign([int attempt = 0]) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (!_align() && attempt < 2) _scheduleAlign(attempt + 1);
    });
  }

  static Rect _globalRect(RenderBox box) =>
      box.localToGlobal(Offset.zero) & box.size;

  /// מחזיר false כשהשורה או העותק הנסתר עוד לא פרוסים.
  bool _align() {
    final row = context.findRenderObject();
    final measured = _measureKey.currentContext?.findRenderObject();
    final overlay = Overlay.maybeOf(context)?.context.findRenderObject();
    if (row is! RenderBox ||
        !row.hasSize ||
        measured is! RenderBox ||
        !measured.hasSize ||
        overlay is! RenderBox) {
      return false;
    }

    // כמו ש-SubmenuButton ו-_MenuPanel מחשבים (בלי menuStyle משלו).
    final style = MenuTheme.of(context).style;
    final pad =
        (style?.padding?.resolve(const {}) ??
                const EdgeInsetsDirectional.symmetric(vertical: 8))
            .resolve(Directionality.of(context));
    final minWidth = style?.minimumSize?.resolve(const {})?.width ?? 0;
    final width = max(measured.size.width + pad.horizontal, minWidth);
    final height = measured.size.height + pad.vertical;

    final rowRect = _globalRect(row);
    final screen = _globalRect(overlay);
    final fitsBeside =
        width <= max(rowRect.left - screen.left, screen.right - rowRect.right);

    // די בשורה שלמה אחת כדי לגלול גם כשהמקלדת מצמצמת את החלון.
    final above = rowRect.top - screen.top;
    final maxHeight =
        !fitsBeside && height > above && above >= rowRect.height + pad.vertical
        ? above
        : null;

    // ראש הלוח = ראש השורה - pad.top + dy (את pad.top מוריד SubmenuButton).
    final next = fitsBeside
        // תחתית הלוח = תחתית השורה + pad.bottom.
        ? Offset(0, rowRect.height - measured.size.height)
        // תחתית הלוח = ראש השורה. dx = -רוחב השורה מיישר את הלוח לקצה
        // ההתחלה של השורה, בשני הכיוונים.
        : Offset(-rowRect.width, pad.top - (maxHeight ?? height));
    if ((next - _offset).distance > 0.5 || maxHeight != _maxHeight) {
      setState(() {
        _offset = next;
        _maxHeight = maxHeight;
      });
    }
    return true;
  }

  @override
  Widget build(BuildContext context) {
    return Stack(
      clipBehavior: Clip.none,
      children: [
        SubmenuButton(
          leadingIcon: widget.leadingIcon,
          alignmentOffset: _offset,
          // רק maximumSize: שאר המאפיינים, כולל הריפוד, ממשיכים להגיע
          // מה-MenuTheme.
          menuStyle: _maxHeight == null
              ? null
              : MenuStyle(
                  maximumSize: WidgetStatePropertyAll(
                    Size(double.infinity, _maxHeight!),
                  ),
                ),
          // רשת ביטחון, למשל אם החלון שינה גודל מאז שהתפריט נפתח.
          onOpen: _scheduleAlign,
          menuChildren: widget.menuChildren,
          child: widget.child,
        ),
        // עותק נסתר למדידה: נפרס אבל לא מצויר, לא נלחץ ולא מקבל פוקוס.
        // ממוקם (PositionedDirectional) ולכן לא משפיע על גודל השורה ועל רוחב התפריט.
        PositionedDirectional(
          top: 0,
          start: 0,
          child: Offstage(
            child: ExcludeFocus(
              child: IntrinsicWidth(
                key: _measureKey,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: widget.menuChildren,
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}
