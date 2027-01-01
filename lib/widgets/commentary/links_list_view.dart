import 'dart:async';

import 'package:collection/collection.dart' show lowerBound;
import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:otzaria_icons/otzaria_icons.dart';
import 'package:flutter/foundation.dart' show AsyncCallback;
import 'package:flutter/material.dart';
import 'package:otzaria/text_book/view/selection/selected_text_drag.dart';
import 'package:otzaria/theme/app_density.dart';
import 'package:flutter/rendering.dart' show SelectedContent;
import 'package:otzaria/theme/app_fonts.dart';
import 'package:otzaria/theme/app_motion.dart';
import 'package:otzaria/theme/app_surfaces.dart';
import 'package:otzaria/theme/app_tokens.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:otzaria/widgets/misc/expanding_chevron.dart';
import 'package:otzaria/widgets/misc/keep_selection_focus_node.dart';
import 'package:otzaria/widgets/controls/app_icon_button.dart';
import 'package:otzaria/widgets/navigation/search_result_navigator.dart';
import 'package:otzaria/widgets/misc/app_menu_exports.dart';
import 'package:otzaria/widgets/misc/middle_click_open.dart';
import 'package:otzaria/models/link_types.dart';
import 'package:otzaria/models/links.dart';
import 'package:otzaria/personal_notes/repository/personal_notes_repository.dart';
import 'package:otzaria/personal_notes/storage/personal_notes_changes.dart';
import 'package:otzaria/personal_notes/utils/personal_notes_book_key.dart';
import 'package:otzaria/widgets/commentary/commentary_content.dart'
    show CommentaryNotesByLine, indexCommentaryNotesByLine;
import 'package:otzaria/services/commentary_service.dart';
import 'package:otzaria/services/target_line_links_service.dart';
import 'package:otzaria/settings/settings_exports.dart';
import 'package:otzaria/tabs/models/tab.dart';
import 'package:otzaria/book_common/utils/commentary_search_utils.dart';
import 'package:otzaria/book_common/utils/link_anchor_markers.dart';
import 'package:otzaria/book_common/utils/link_anchor_regions.dart';
import 'package:otzaria/tools/dictionary/widgets/laaz_commentary_subblock.dart';
import 'package:otzaria/widgets/feedback/app_future_builder.dart';
import 'package:otzaria/widgets/feedback/otzaria_empty_state.dart';
import 'package:otzaria/widgets/lists/filter_chips_widget.dart';
import 'package:otzaria/utils/navigation/talmud_bavli_open_format.dart';
import 'package:otzaria/text_display/models/text_display_profile.dart';
import 'package:otzaria/utils/text/text_manipulation.dart' as utils;
import 'package:otzaria/utils/ui/context_menu_utils.dart';
import 'package:otzaria/widgets/selection/pen_selection_gestures.dart';
import 'package:otzaria/widgets/text/otzaria_search_field.dart';
import 'package:otzaria/widgets/text/rtl_selection_shortcuts.dart';
import 'package:otzaria/widgets/text/selection_copy_shortcuts.dart';
import 'package:otzaria/widgets/commentary/panel_anchor_links.dart';
import 'package:otzaria/widgets/smart_text/long_line_chunks.dart';
import 'package:otzaria/widgets/smart_text/smart_text.dart';
import 'package:otzaria/text_book/view/selection/selection_sync_controller.dart';
import 'package:otzaria/book_common/selection/commentary_copy_guard.dart';
import 'package:otzaria/book_common/selection/selection_hit_test.dart';
import 'package:otzaria/widgets/feedback/scrollable_positioned_list_scrollbar.dart';
import 'package:otzaria/shortcuts/find_result_shortcuts.dart';
import 'package:positioned_sliver_list/positioned_list.dart';

@visibleForTesting
RenderSettings buildSelectedLinkRenderSettings({
  required SettingsState settingsState,
  required TextDisplayProfile displayProfile,
  required String searchText,
}) {
  return RenderSettings.fromProfile(
    displayProfile,
    searchText: searchText,
    fontSize: settingsState.commentatorsFontSize,
    fontFamily: settingsState.commentatorsFontFamily,
    fontWeight: settingsState.commentatorsFontBold ? FontWeight.bold : null,
    lineHeight: settingsState.lineHeight,
    justifyText: true,
    // חייב להתאים ל-partialWordMatch של הסינון, אחרת קישור נכנס לרשימה
    // בלי שההתאמה שהכניסה אותו מודגשת בו.
    partialWordHighlight: true,
  );
}

String _selectedLinkBookKey(Link link) =>
    '${link.targetSource.wireKey}_${link.targetCategoryId ?? ''}_${link.targetBookId ?? ''}';

@visibleForTesting
String buildSelectedLinkContentKey(Link link) => link.contentIdentityKey;

@visibleForTesting
String buildSelectedLinkInstanceKey(Link link) {
  final target = _selectedLinkBookKey(link);
  return '${link.path2}_${link.index1}_${link.index2}_${link.index2End ?? ''}_${link.heRef}_${link.start}_${link.end}_${link.connectionType}_$target';
}

/// זהות קטע היעד, כולל המסד והספר, בלי שורת המקור (index1).
@visibleForTesting
String buildSelectedLinkTargetKey(Link link) {
  final target = _selectedLinkBookKey(link);
  return '${link.path2}_${link.index2}_${link.index2End ?? ''}_${link.start}_${link.end}_${link.connectionType}_${link.targetFileType ?? ''}_$target';
}

/// מסיר קישורים כפולים לאותו קטע-יעד. הקטע המוצג פורש כמה שורות מקור, ואותו
/// קטע-יעד מקושר לעיתים מכמה מהן — בלי המיזוג הוא מופיע ברשימה כמה פעמים.
List<Link> dedupeLinksByTarget(
  List<Link> links, {
  Set<Link> sectionLinks = const {},
  Set<Link> preferredLinks = const {},
}) {
  final byTarget = <String, Link>{};
  final coveringRanges = lastSectionsByCoveringRange(links, sectionLinks);
  int priority(Link link) => preferredLinks.contains(link)
      ? 2
      : (sectionLinks.contains(link) || coveringRanges.containsKey(link)
            ? 1
            : 0);

  for (final link in links) {
    final key = buildSelectedLinkTargetKey(link);
    final previous = byTarget[key];
    if (previous == null || priority(link) > priority(previous)) {
      byTarget[key] = link;
    }
  }
  return byTarget.values.toList();
}

@visibleForTesting
String buildSelectedLinksSearchKey({
  required String searchQuery,
  required bool searchInContent,
  required List<Link> links,
  Set<String> selectedLinkTypes = const {},
  Set<Link> sectionLinks = const {},
  Set<Link> preferredLinks = const {},
}) {
  // רשימה אינה משתנה אחרי שנבנתה, ולכן הקלדה אינה גוזרת שוב את מפתחות כולה.
  final linksSignature = _linksSignatures[links] ??= links
      .map(buildSelectedLinkInstanceKey)
      .join('|');
  // סדר יציב — Set.toString() אינו מבטיח סדר, ומפתח מתחלף היה מרענן לשווא.
  final typesSignature = (selectedLinkTypes.toList()..sort()).join(',');
  String prioritySignature(Set<Link> group) => group.isEmpty
      ? ''
      : links.where(group.contains).map(buildSelectedLinkInstanceKey).join('|');
  return '${searchQuery}_$searchInContent|$typesSignature|$linksSignature'
      '|${prioritySignature(sectionLinks)}|${prioritySignature(preferredLinks)}';
}

final _linksSignatures = Expando<String>('linksSignature');

/// מפתחות צ׳יפי הסינון של [links], בסדר התצוגה. סוג בעל תווית משמעותית מקבל
/// צ׳יפ משלו; שאר הסוגים ([LinkTypes.eraGroupedTypes]) מקובצים לפי דור ספר
/// היעד. הסדר: סוגים ייעודיים (לפי [_typeChipOrder]) ואז דורות לפי סדר הדורות.
@visibleForTesting
List<String> buildLinkChipKeys(List<Link> links, {String? openBookTitle}) {
  final keys = <String>{};
  for (final link in links) {
    keys.addAll(
      CommentaryService.linkChipKeys(link, openBookTitle: openBookTitle),
    );
  }

  return keys.toList()..sort((a, b) {
    final eraA = CommentaryService.eraFromChipKey(a);
    final eraB = CommentaryService.eraFromChipKey(b);
    // דורות תמיד אחרי הסוגים הייעודיים.
    if ((eraA == null) != (eraB == null)) return eraA == null ? -1 : 1;
    if (eraA != null) return eraA.order.compareTo(eraB!.order);

    final indexA = _typeChipOrder.indexOf(a);
    final indexB = _typeChipOrder.indexOf(b);
    if (indexA != indexB) {
      if (indexA == -1) return 1;
      if (indexB == -1) return -1;
      return indexA.compareTo(indexB);
    }
    return a.compareTo(b);
  });
}

/// הבחירה האפקטיבית: רק מפתחות שקיימים בצ׳יפים. בחירה שאין לה אף צ׳יפ קיים
/// (הגדרה שנשמרה כשמפתחות הצ׳יפים היו אחרים) מוחזרת כריקה = הצג הכל.
@visibleForTesting
Set<String> effectiveSelectedLinkTypes({
  required Set<String> selectedTypes,
  required List<String> availableKeys,
}) {
  if (selectedTypes.isEmpty) return const {};
  final available = availableKeys.toSet();
  return selectedTypes.where(available.contains).toSet();
}

/// חתימת הכותרות שדורותיהן נטענו. גרסת המטמון נכללת כי אחרי `clearEraCache`
/// הכותרות זהות אך המטמון ריק, וטעינה מחדש נדרשת.
@visibleForTesting
String buildEraPreloadSignature(Set<String> titles) =>
    '${CommentaryService.eraCacheVersion}|${(titles.toList()..sort()).join('|')}';

/// קישורי ההפניה שמהם נבנים הצ׳יפים — כל קישורי חלון הקריאה, לא רק הנראים,
/// כדי ששורת הצ׳יפים לא תקפוץ בדפדוף והבחירה לא תתאפס.
@visibleForTesting
List<Link> chipSourceLinks(List<Link> links) => links
    .where(
      (link) =>
          !LinkTypes.isDependentTextLink(link.connectionType) &&
          link.start == null &&
          link.end == null,
    )
    .toList();

@visibleForTesting
const Key linkTypeChipsRowKey = Key('link_type_chips_row');

@visibleForTesting
const Key linkEraChipsRowKey = Key('link_era_chips_row');

/// מפתחות הצ׳יפים מפוצלים לשני צירי המיון: `types` (סוג הקישור) ו-`eras`
/// (דור המחבר). הסדר בתוך כל ציר נשמר כפי שהתקבל.
@visibleForTesting
({List<String> types, List<String> eras}) splitChipKeysByAxis(
  List<String> keys,
) {
  final types = <String>[];
  final eras = <String>[];
  for (final key in keys) {
    (LinkTypes.isEraKey(key) ? eras : types).add(key);
  }
  return (types: types, eras: eras);
}

/// הבחירה השמורה החדשה אחרי לחיצה על צ׳יפ. הצ׳יפים מציגים רק את הבחירה
/// האפקטיבית, ולכן מחילים את הדלתא על הבחירה השמורה המלאה — אחרת כל מפתח
/// שאינו קיים כרגע היה נמחק.
@visibleForTesting
Set<String> applyChipSelectionDelta({
  required Set<String> savedTypes,
  required Set<String> effectiveTypes,
  required Set<String> newSelection,
}) {
  final added = newSelection.difference(effectiveTypes);
  final removed = effectiveTypes.difference(newSelection);
  return savedTypes.union(added).difference(removed);
}

/// סדר הצ׳יפים של הסוגים הייעודיים. סוג שאינו כאן מוצג אחריהם, אלפביתית.
const List<String> _typeChipOrder = [
  // SOURCE הוא ספר הבסיס שממנו נפתח המפרש — המידע הישיר ביותר לקטע הנלמד.
  LinkTypes.source,
  LinkTypes.einMishpat,
  LinkTypes.sifreiMitzvot,
  LinkTypes.mesoratHashas,
  LinkTypes.mishnahInTalmud,
  LinkTypes.quotation,
  LinkTypes.law,
  LinkTypes.liturgy,
  LinkTypes.summary,
  LinkTypes.footnotes,
  LinkTypes.allusion,
  LinkTypes.altToc,
  // אחרון שבסוגים — חוצץ בין הסוגים הייעודיים לצ׳יפי הדורות שאחריהם.
  LinkTypes.onBookKey,
];

/// רשימת הקישורים (לא-מפרשים) של הקטע המוצג: צ׳יפי סינון לפי סוג ודור,
/// חיפוש בכותרת ובתוכן, ורינדור ב-[SmartTextWidget].
///
/// חסר-תלות ב-`TextBookBloc` בכוונה — הנתונים נכנסים כפרמטרים והשינויים
/// יוצאים בקולבקים, כדי שגם חלונית ה-PDF (שאין בה BLoC של טקסט) תציג את
/// אותה רשימה בדיוק. ראה [SelectedLineLinksView] למתאם של כרטיסיית הטקסט.
class LinksListView extends StatefulWidget {
  /// הקישורים להצגה ברשימה — הקטע הנראה, ללא קישורי-תווים (inline).
  final List<Link> links;

  /// כל קישורי חלון הקריאה. מהם נבנים הצ׳יפים, כדי שצ׳יפ לא ייעלם בדפדוף
  /// ושהבחירה לא תתאפס.
  final List<Link> chipSourceLinks;

  /// שם הספר הפתוח — לתווית צ׳יפ "על <הספר>".
  final String openBookTitle;

  /// הבחירה השמורה של סוגי הקישורים (ריקה = הצג הכל).
  final Set<String> selectedLinkTypes;
  final ValueChanged<Set<String>> onSelectedLinkTypesChanged;

  final Function(OpenedTab) openBookCallback;
  final double fontSize;

  /// פרופיל התצוגה שחל על תוכן הקישורים.
  final TextDisplayProfile displayProfile;

  /// פרופיל ערוץ ההעתקה; null = כמו התצוגה.
  final TextDisplayProfile? copyDisplayProfile;

  /// false כשציוני המפרשים כבויים בגוף הספר: ההפניה בלי אות הסימון.
  final bool showAnchorMarkers;

  final SelectionSyncController? selectionSyncController;

  /// מזהה התוכן המוצג; שינויו מאפס גלילה ובחירה אך משמר חיפוש וסינון.
  final Object? contentScopeKey;

  /// ההודעה כשאין קישורים כלל.
  final String emptyMessage;

  final Set<Link> sectionLinks;

  /// קישורי הסעיפים שבבחירה בטקסט, שמוצגים בראש הרשימה.
  final Set<Link> preferredLinks;

  /// The feature supplies an action with its own captured source identity.
  final AsyncCallback? Function(BuildContext, Link)? reportActionForLink;

  /// טוען את ההערות האישיות של ספר היעד, לסימונן בקטע; null — בלי סימון.
  final PersonalNotesLoader? personalNotesLoader;

  const LinksListView({
    super.key,
    required this.links,
    required this.chipSourceLinks,
    required this.openBookTitle,
    required this.selectedLinkTypes,
    required this.onSelectedLinkTypesChanged,
    required this.openBookCallback,
    required this.fontSize,
    required this.displayProfile,
    this.copyDisplayProfile,
    this.showAnchorMarkers = true,
    this.selectionSyncController,
    this.contentScopeKey,
    this.reportActionForLink,
    this.emptyMessage = 'לא נמצאו קישורים לקטע הנבחר',
    this.sectionLinks = const {},
    this.preferredLinks = const {},
    this.personalNotesLoader,
  });

  @override
  State<LinksListView> createState() => _LinksListViewState();
}

class _LinksListViewState extends State<LinksListView> {
  final TextEditingController _searchController = TextEditingController();
  final ItemScrollController _itemScrollController = ItemScrollController();
  String _searchQuery = '';
  final Map<String, Future<String>> _contentCache = {};
  final Set<String> _failedContentKeys = {};
  // תוצאת ה-Future שב-_contentCache, ולא link.loadedContent: המטמון הזה אינו
  // מתנקה ברענון מסד.
  final Map<String, String> _loadedContent = {};
  final Map<String, bool> _expanded = {};
  bool _searchInContent = false;
  bool _showFilters = true;
  Future<List<Link>>? _filteredLinksFuture;
  String _lastSearchKey = '';
  int _searchGeneration = 0;
  Object? _lastSearchInputs;
  (List<Link>, Set<Link>, Set<Link>)? _dedupedInputs;
  List<Link> _dedupedLinks = const [];
  List<Link>? _sortedSource;
  int _sortedEraVersion = -1;
  List<Link> _sortedLinks = const [];
  List<Link>? _searchTextsSource;
  List<(String, String)> _searchTexts = const [];
  final Set<String> _linksWithSearchResults = {}; // קישורים עם תוצאות חיפוש
  // null = החיפוש עוד לא הסתיים (או נוקה); -1 = עוד לא נווטה תוצאה.
  // לכל קישור נשמר האינדקס שאחרי ההתאמה האחרונה בו.
  ({List<Link> links, List<int> ends})? _results;
  int get _resultCount => _results?.ends.lastOrNull ?? 0;
  int _currentResult = -1;
  // המפתח שייך לגוף המרונדר; אין להחזיק דרכו את צומת הפוקוס אחרי הסרת הגוף.
  final _bodyKeys = Expando<WeakReference<GlobalKey>>();
  // ExpansionTile קורא initiallyExpanded רק בבנייה; מפתח חדש בונה אותו מחדש פתוח.
  final Map<String, int> _forcedOpen = {};
  final FocusNode _searchFocusNode = FocusNode();
  String? _savedSelectedText; // טקסט נבחר לתפריט הקשר
  bool _anchorHandledTap = false;
  Link? _savedSelectedLink; // ה-link שממנו נבחר הטקסט
  final Object _selectionOwner = Object();
  int _selectionRevision = 0;
  String _preloadedEraTitles = '';
  int _eraGeneration = 0;
  List<Link>? _cachedChipLinksSource;
  String? _cachedChipCountsBookTitle;
  int _cachedChipCountsEraGeneration = -1;
  List<String> _cachedChipKeys = const [];

  // הערות אישיות לפי ספר יעד, כמו בקבוצות המפרשים (commentary_list_base).
  final Map<String, Future<CommentaryNotesByLine>> _personalNotesByBook = {};
  StreamSubscription<String>? _notesChangesSubscription;

  @override
  void initState() {
    super.initState();
    widget.selectionSyncController?.addListener(_handleExternalSelectionChange);
    _notesChangesSubscription = PersonalNotesChanges.stream.listen((bookId) {
      if (!mounted || !_personalNotesByBook.containsKey(bookId)) return;
      setState(() {
        _personalNotesByBook.remove(bookId);
      });
    });
  }

  Future<CommentaryNotesByLine>? _personalNotesFor(Link link) {
    final loader = widget.personalNotesLoader;
    if (loader == null) return null;
    final key = personalNotesBookKeyFor(
      utils.getTitleFromPath(link.path2),
      link.targetSource,
    );
    return _personalNotesByBook.putIfAbsent(key, () async {
      final notes = await loader(key, categoryId: link.targetCategoryId);
      return indexCommentaryNotesByLine(notes);
    });
  }

  @override
  void dispose() {
    _notesChangesSubscription?.cancel();
    widget.selectionSyncController?.removeListener(
      _handleExternalSelectionChange,
    );
    _searchController.dispose();
    _searchFocusNode.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant LinksListView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.personalNotesLoader != widget.personalNotesLoader ||
        oldWidget.openBookTitle != widget.openBookTitle) {
      _personalNotesByBook.clear();
    }
    if (oldWidget.selectionSyncController != widget.selectionSyncController) {
      oldWidget.selectionSyncController?.removeListener(
        _handleExternalSelectionChange,
      );
      widget.selectionSyncController?.addListener(
        _handleExternalSelectionChange,
      );
    }
    if (oldWidget.contentScopeKey != widget.contentScopeKey) {
      widget.selectionSyncController?.clear(_selectionOwner);
      _savedSelectedText = null;
      _savedSelectedLink = null;
      _selectionRevision++;
      final contentScopeKey = widget.contentScopeKey;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted ||
            widget.contentScopeKey != contentScopeKey ||
            !_itemScrollController.isAttached) {
          return;
        }
        _itemScrollController.jumpTo(index: 0);
      });
    }
  }

  void _handleExternalSelectionChange() {
    final controller = widget.selectionSyncController;
    if (controller == null || !mounted) {
      return;
    }

    final shouldClear = shouldClearSelectionOnExternalChange(
      activeOwner: controller.activeOwner,
      selfOwner: _selectionOwner,
      hasOwnSelection: _savedSelectedText != null,
    );
    if (!shouldClear) {
      return;
    }

    // כאן הניקוי כן נעשה בהחלפת מפתח: הרשימה מרנדרת SelectionArea לכל קישור
    // מורחב, ולכן אין GlobalKey יחיד לפנות אליו. ההריסה בטוחה — אין כאן אזור
    // בחירה מקונן שאפשר להרוס לו את הבחירה.
    setState(() {
      _selectionRevision++;
      _savedSelectedText = null;
      _savedSelectedLink = null;
    });
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: _buildPanel);

  Widget _buildPanel(BuildContext context, BoxConstraints constraints) {
    final links = _dedupedFor(widget.links);
    final openBookTitle = widget.openBookTitle;
    final chipKeys = _chipKeysFor(widget.chipSourceLinks, openBookTitle);
    final effectiveTypes = effectiveSelectedLinkTypes(
      selectedTypes: widget.selectedLinkTypes,
      availableKeys: chipKeys,
    );
    final chipAxes = splitChipKeysByAxis(chipKeys);
    String chipLabel(String key) =>
        CommentaryService.chipKeyLabel(key, openBookTitle: openBookTitle);
    final linksList = _buildLinksList(links, effectiveTypes, openBookTitle);
    final density = AppDensity.of(context);
    final isCompact = density.isCompact;
    return Column(
      children: [
        // שדה חיפוש
        Padding(
          padding: EdgeInsets.all(density.spacing(AppTokens.spaceSM)),
          child: Column(
            children: [
              Row(
                children: [
                  Expanded(
                    child: FindResultShortcuts(
                      onNext: () => _goToResult(_currentResult + 1),
                      onPrevious: () => _goToResult(_currentResult - 1),
                      child: _buildSearchField(),
                    ),
                  ),
                  if (chipKeys.length > 1)
                    AppIconButton(
                      size: AppIconButtonSize.medium,
                      tooltip: _showFilters ? 'הסתר מסננים' : 'הצג מסננים',
                      isSelected: _showFilters,
                      icon: Icon(
                        _showFilters
                            ? FluentIcons.filter_24_regular
                            : FluentIcons.filter_dismiss_24_regular,
                      ),
                      onPressed: () =>
                          setState(() => _showFilters = !_showFilters),
                    ),
                ],
              ),
              if (_searchQuery.isNotEmpty)
                Padding(
                  padding: EdgeInsets.only(
                    top: density.spacing(AppTokens.spaceSM),
                  ),
                  child: Row(
                    children: [
                      Checkbox(
                        value: _searchInContent,
                        onChanged: (value) {
                          setState(() {
                            _searchInContent = value ?? false;
                          });
                        },
                      ),
                      const Expanded(child: Text('חפש גם בתוכן הקישורים')),
                    ],
                  ),
                ),
            ],
          ),
        ),
        if (chipKeys.length > 1 && _showFilters) ...[
          ConstrainedBox(
            // מגביל את גובה המסננים כדי שלא יכסו את רשימת הקישורים.
            constraints: BoxConstraints(maxHeight: constraints.maxHeight * 0.3),
            child: SingleChildScrollView(
              padding: const EdgeInsetsDirectional.fromSTEB(
                AppTokens.spaceSM,
                0,
                AppTokens.spaceSM,
                AppTokens.spaceXS,
              ),
              // Wrap ולא Row: שני הצירים מתאחדים לשורה אחת רק כשיש רוחב לשניהם,
              // אחרת כל ציר יורד לשורה משלו. הריווח האנכי מגיע מריפוד הקבוצה.
              child: Wrap(
                alignment: WrapAlignment.center,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: AppTokens.spaceMD,
                runSpacing: 0,
                children: [
                  if (chipAxes.types.isNotEmpty)
                    _buildChipGroup(
                      key: linkTypeChipsRowKey,
                      keys: chipAxes.types,
                      savedTypes: widget.selectedLinkTypes,
                      effectiveTypes: effectiveTypes,
                      chipLabel: chipLabel,
                    ),
                  if (chipAxes.eras.isNotEmpty)
                    _buildChipGroup(
                      key: linkEraChipsRowKey,
                      keys: chipAxes.eras,
                      savedTypes: widget.selectedLinkTypes,
                      effectiveTypes: effectiveTypes,
                      chipLabel: chipLabel,
                    ),
                ],
              ),
            ),
          ),
          const SizedBox(height: AppTokens.spaceSM),
        ],
        // תוכן הקישורים
        Expanded(
          child: ListTileTheme.merge(
            // מצומצם: הריווח האנכי של כותרת הפריט (ברירת המחדל של M3 היא 8),
            // וגובה מינימלי לפי יעד הלחיצה של הפלטפורמה (ברירת המחדל 72).
            minVerticalPadding: isCompact ? AppTokens.space2XS : null,
            minTileHeight: isCompact ? AppDensity.minTapTarget(context) : null,
            child: linksList,
          ),
        ),
      ],
    );
  }

  Widget _buildSearchField() {
    final count = _resultCount;
    return OtzariaSearchField(
      controller: _searchController,
      focusNode: _searchFocusNode,
      hintText: 'חפש בתוך הקישורים המוצגים...',
      icon: OtzariaIcons.search_in_links_24_regular,
      // Enter עובר לתוצאה הבאה ונשאר בשדה; בחירת הכול בפוקוס תמחק את
      // השאילתה בהקשה הבאה.
      selectAllOnFocus: false,
      trailingActions: [
        // issue #6550: כמו בחלונית המפרשים (#6152) — גם 0/1 תוצאות, ומונה
        // לפני ניווט.
        if (_searchQuery.isNotEmpty && _results != null)
          SearchResultNavigator(
            current: _currentResult >= 0 ? _currentResult + 1 : null,
            total: count,
            label: _currentResult >= 0
                ? null
                : commentarySearchCountText(count, -1),
            onPrevious: _currentResult > 0
                ? () => _goToResult(_currentResult - 1)
                : null,
            onNext: _currentResult < count - 1
                ? () => _goToResult(_currentResult + 1)
                : null,
          ),
      ],
      onClear: () => setState(() => _searchQuery = ''),
      onChanged: (value) {
        setState(() {
          _searchQuery = value;
        });
      },
      onSubmitted: (_) {
        _goToResult(_currentResult + 1);
        _searchFocusNode.requestFocus();
      },
    );
  }

  /// קבוצת צ׳יפים של ציר מיון אחד. הדלתא מחושבת מול הבחירה האפקטיבית של
  /// *הקבוצה בלבד* — אחרת מפתחות הציר השני היו נחשבים כמי שהוסרו ונמחקים.
  Widget _buildChipGroup({
    required List<String> keys,
    required Set<String> savedTypes,
    required Set<String> effectiveTypes,
    required String Function(String key) chipLabel,
    required Key key,
  }) {
    final rowKeys = keys.toSet();
    final rowSelected = effectiveTypes.intersection(rowKeys);
    return compactFilterChips(
      key: key,
      items: keys,
      selected: rowSelected.toList(),
      labelBuilder: chipLabel,
      onSelectionChanged: (selected) => widget.onSelectedLinkTypesChanged(
        applyChipSelectionDelta(
          savedTypes: savedTypes,
          effectiveTypes: rowSelected,
          newSelection: selected.toSet(),
        ),
      ),
    );
  }

  /// הרשימה מתחלפת עם הקטע בלבד; הרחבת פריט או הקלדה אינן גוזרות מחדש את
  /// מפתחות היעד של כל הקישורים.
  List<Link> _dedupedFor(List<Link> links) {
    final inputs = (links, widget.sectionLinks, widget.preferredLinks);
    if (_dedupedInputs != inputs) {
      _dedupedInputs = inputs;
      _dedupedLinks = dedupeLinksByTarget(
        links,
        sectionLinks: widget.sectionLinks,
        preferredLinks: widget.preferredLinks,
      );
    }
    return _dedupedLinks;
  }

  /// צ׳יפי הסינון של כל קישורי החלון, ממומשים לפי זהות הרשימה. `copyWith`
  /// מעביר את `links` באותה הפניה בגלילה, ולכן זהות היא מפתח נכון וזול.
  List<String> _chipKeysFor(List<Link> stateLinks, String openBookTitle) {
    // התחממות מטמון הדורות משנה מפתחות צ׳יפים, ולכן היא חלק ממפתח המימוש.
    if (identical(_cachedChipLinksSource, stateLinks) &&
        _cachedChipCountsBookTitle == openBookTitle &&
        _cachedChipCountsEraGeneration == _eraGeneration) {
      return _cachedChipKeys;
    }

    final chipLinks = chipSourceLinks(stateLinks);
    _ensureErasPreloaded(chipLinks);
    _cachedChipLinksSource = stateLinks;
    _cachedChipCountsBookTitle = openBookTitle;
    _cachedChipCountsEraGeneration = _eraGeneration;
    _cachedChipKeys = buildLinkChipKeys(
      chipLinks,
      openBookTitle: openBookTitle,
    );
    return _cachedChipKeys;
  }

  /// מטמון הדורות נקרא סינכרונית ב-build; בלי טעינה מוקדמת כל הקישורים ייפלו
  /// לצ׳יפ "ספרים נוספים". הטעינה אסינכרונית ומרעננת את ה-build בסיומה.
  void _ensureErasPreloaded(List<Link> links) {
    final eraLinks = links
        .where((link) => LinkTypes.isEraGroupedType(link.connectionType))
        .toList();
    final titles = eraLinks
        .map((link) => utils.getTitleFromPath(link.path2))
        .toSet();
    if (titles.isEmpty) return;

    final signature = buildEraPreloadSignature(titles);
    if (_preloadedEraTitles == signature) return;
    _preloadedEraTitles = signature;

    CommentaryService.preloadErasForLinks(eraLinks).then((_) {
      // בחירת שורה מהירה מייתרת טעינה קודמת — rebuild מיותר.
      if (mounted && _preloadedEraTitles == signature) {
        setState(() => _eraGeneration++);
      }
    });
  }

  /// פותח את יעד הקישור בכרטיסייה חדשה (טקסט או PDF, לפי תבנית הפתיחה).
  Future<void> _navigateToLink(Link link) =>
      openLinkTarget(link, (tab) => widget.openBookCallback(tab));

  Widget _buildLinksList(
    List<Link> links,
    Set<String> selectedTypes,
    String? openBookTitle,
  ) {
    if (links.isEmpty) {
      _clearSearch();
      return _buildEmptyMessage(widget.emptyMessage);
    }

    // קבוצה ריקה = הצג הכל. כמה צ׳יפים נבחרים = איחוד, ולכן די בחיתוך אחד.
    final typeFilteredLinks = selectedTypes.isEmpty
        ? links
        : links
              .where(
                (link) => CommentaryService.linkChipKeys(
                  link,
                  openBookTitle: openBookTitle,
                ).any(selectedTypes.contains),
              )
              .toList();

    // הצ׳יפים נבנים מקישורי כל חלון הקריאה בעוד הרשימה מציגה את הקטע הנראה
    // בלבד, ולכן צ׳יפ שנבחר עשוי לא להתאים לאף קישור כאן.
    if (typeFilteredLinks.isEmpty) {
      _clearSearch();
      return _buildEmptyMessage('לא נמצאו קישורים מהסוגים שנבחרו');
    }

    // אותם קלטים בדיוק נותנים אותו מפתח; בלי הבדיקה כל בנייה מחשבת מפתח לכל קישור.
    final searchInputs = (
      _searchQuery,
      _searchInContent,
      typeFilteredLinks,
      selectedTypes,
      widget.sectionLinks,
      widget.preferredLinks,
    );
    if (searchInputs != _lastSearchInputs) {
      _lastSearchInputs = searchInputs;
      final searchKey = buildSelectedLinksSearchKey(
        searchQuery: _searchQuery,
        searchInContent: _searchInContent,
        links: typeFilteredLinks,
        selectedLinkTypes: selectedTypes,
        sectionLinks: widget.sectionLinks,
        preferredLinks: widget.preferredLinks,
      );
      // Future חדש רק כשהחיפוש השתנה, גם כשהרשימה עצמה הוחלפה.
      if (_lastSearchKey != searchKey) {
        _lastSearchKey = searchKey;
        _results = null;
        _filteredLinksFuture = _filterLinksAsync(
          typeFilteredLinks,
          ++_searchGeneration,
        );
      }
    }

    return AppFutureBuilder<List<Link>>(
      future: _filteredLinksFuture,
      builder: (context, data) {
        final filteredLinks = data;
        if (filteredLinks.isEmpty) {
          return _buildEmptyMessage('לא נמצאו קישורים התואמים לחיפוש');
        }

        return ScrollablePositionedListScrollbar(
          scrollController: _itemScrollController,
          itemCount: filteredLinks.length,
          child: ScrollablePositionedList.builder(
            itemScrollController: _itemScrollController,
            // נבנית מחדש בכל קטע ואין בה scrollTo, ולכן די בחצי מסך. רשימות הקריאה
            // צריכות יותר, כדי ש-scrollTo ליעד קרוב יגיע בגלילה חלקה.
            cacheExtentScreens: 0.5,
            itemCount: filteredLinks.length,
            itemBuilder: (context, index) {
              final link = filteredLinks[index];
              return _buildExpansionTile(link);
            },
          ),
        );
      },
    );
  }

  Widget _buildEmptyMessage(String message) {
    return OtzariaEmptyState(
      isCompact: true,
      icon: OtzariaIcons.links_24_regular,
      title: message,
    );
  }

  /// סדר הדורות אינו תלוי בשאילתה: ממיינים פעם אחת לרשימה ולא בכל הקשה.
  Future<List<Link>> _sortedByEra(List<Link> links) async {
    if (links.length <= 1) return links;
    final eraVersion = CommentaryService.eraCacheVersion;
    if (identical(links, _sortedSource) && eraVersion == _sortedEraVersion) {
      return _sortedLinks;
    }
    await CommentaryService.preloadErasForLinks(links);
    // מיון ללא דורות הוא זמני. בלי await בין המיון לבדיקה, שניהם רואים
    // אותו מטמון גם כשפאנל אחר משלים טעינת דורות במקביל.
    final sorted = CommentaryService.sortLinksByEraSync(links);
    if (eraVersion == CommentaryService.eraCacheVersion &&
        CommentaryService.hasCachedErasForLinks(links)) {
      _sortedSource = links;
      _sortedEraVersion = eraVersion;
      _sortedLinks = sorted;
    }
    return sorted;
  }

  /// הכותרת ושם הספר של כל קישור, מוקטנים — פעם אחת לרשימה ממוינת.
  List<(String, String)> _searchTextsFor(List<Link> sortedLinks) {
    if (!identical(sortedLinks, _searchTextsSource)) {
      _searchTextsSource = sortedLinks;
      _searchTexts = [
        for (final link in sortedLinks)
          (
            link.heRef.toLowerCase(),
            utils.getTitleFromPath(link.path2).toLowerCase(),
          ),
      ];
    }
    return _searchTexts;
  }

  void _clearSearch() {
    _searchGeneration++;
    _lastSearchInputs = null;
    _lastSearchKey = '';
    _results = null;
  }

  // פונקציה אסינכרונית לסינון הקישורים עם חיפוש בתוכן
  Future<List<Link>> _filterLinksAsync(List<Link> links, int generation) async {
    _linksWithSearchResults.clear(); // איפוס רשימת הקישורים עם תוצאות

    // מיון הקישורים לפי סדר הדורות (כמו במפרשים)
    final sectionLinks = widget.sectionLinks;
    final preferredLinks = widget.preferredLinks;
    final sorted = await _sortedByEra(links);
    if (!mounted || generation != _searchGeneration) return const [];
    final sortedLinks = withPreferredFirst(
      withSectionLinksFirst(sorted, sectionLinks),
      preferredLinks,
    );

    if (_searchQuery.isEmpty) {
      return sortedLinks;
    }

    final query = _searchQuery.toLowerCase();
    final searchTexts = _searchTextsFor(sortedLinks);
    final filteredLinks = <Link>[];
    final resultEnds = <int>[];
    var count = 0;
    var firstContentHit = -1;

    for (var i = 0; i < sortedLinks.length; i++) {
      final link = sortedLinks[i];
      final (title, bookTitle) = searchTexts[i];

      // התאמת כותרת זמינה גם כשהתוכן טרם נטען.
      if (title.contains(query) || bookTitle.contains(query)) {
        resultEnds.add(++count);
        filteredLinks.add(link);
        continue;
      }

      // חיפוש בתוכן אם הופעל
      if (_searchInContent) {
        String content;
        try {
          content = await link.content;
        } catch (_) {
          content = '';
        }
        if (!mounted || generation != _searchGeneration) return const [];
        // אותו מונה של חיפוש המפרשים: מתעלם מניקוד ומפיסוק כמו כל משטחי
        // החיפוש, ותואם את ההדגשה ש-SmartTextWidget מרנדר על אותו תוכן.
        // הפענוח קודם לספירה — `&nbsp;` בין מילים היה חוסם ביטוי שהמשתמש רואה
        // כרווח רגיל.
        final matches = countCommentarySearchMatches(
          content: utils.stripHtmlIfNeeded(content),
          query: _searchQuery,
          displayProfile: widget.displayProfile,
          partialWordMatch: true,
        );
        if (matches > 0) {
          final instanceKey = buildSelectedLinkInstanceKey(link);
          if (firstContentHit < 0) firstContentHit = count;
          count += matches;
          resultEnds.add(count);
          filteredLinks.add(link);
          _linksWithSearchResults.add(instanceKey); // מסמן שיש תוצאות בתוכן
          _cacheLinkContent(buildSelectedLinkContentKey(link), link);
        }
      }
    }

    // התוצאה הנוכחית היא ההתאמה הראשונה בתוכן; אם אין — אף אחת,
    // ו-Enter הראשון מגיע לראשון ברשימה.
    _results = (links: filteredLinks, ends: resultEnds);
    _currentResult = firstContentHit;
    // הרענון מציג את מונה התוצאות בשדה, שנבנה מחוץ ל-FutureBuilder.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || generation != _searchGeneration) return;
      if (firstContentHit >= 0) {
        _goToResult(_currentResult);
      } else {
        setState(() {});
      }
    });
    return filteredLinks;
  }

  void _goToResult(int index) {
    final results = _results;
    if (results == null || index < 0 || index >= _resultCount) return;
    final item = lowerBound(results.ends, index + 1);
    final link = results.links[item];
    final start = item == 0 ? 0 : results.ends[item - 1];
    final instanceKey = buildSelectedLinkInstanceKey(link);
    final match = _linksWithSearchResults.contains(instanceKey)
        ? index - start
        : -1;
    final contentKey = buildSelectedLinkContentKey(link);
    if (!_contentCache.containsKey(contentKey) ||
        _failedContentKeys.contains(contentKey)) {
      _cacheLinkContent(contentKey, link);
    }
    setState(() {
      _currentResult = index;
      if (_expanded[instanceKey] != true) {
        _forcedOpen.update(
          instanceKey,
          (revision) => revision + 1,
          ifAbsent: () => 1,
        );
      }
      _expanded[instanceKey] = true;
    });
    final generation = _searchGeneration;
    bool isCurrent() =>
        mounted && generation == _searchGeneration && _currentResult == index;
    final content = _loadedContent[contentKey];
    // התאמה בתוכן: אליה, כמו בחלונית המפרשים. בכותרת בלבד: לראש הקישור.
    final target = match < 0
        ? null
        : commentarySearchMatchTarget(
            // קישור שזה עתה נפתח: גופו נבנה רק בפריים הגלילה.
            renderedBody: () {
              final bodyKey = _bodyKeys[link]?.target;
              return bodyKey == null
                  ? null
                  : CommentarySelectionTracker.renderedBodyIn(bodyKey);
            },
            content: content == null ? null : utils.stripHtmlIfNeeded(content),
            query: _searchQuery,
            displayProfile: widget.displayProfile,
            matchIndex: match,
          );
    final alignment = match < 0 ? 0.0 : 0.1;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!isCurrent() || !_itemScrollController.isAttached) return;
      await AppMotion.scroll(
        context,
        AppTokens.animNormal,
        animate: (duration) => _itemScrollController.scrollTo(
          index: item,
          alignment: alignment,
          duration: duration,
          curve: Curves.easeInOut,
          targetRectResolver: target,
        ),
        jump: () => _itemScrollController.jumpTo(
          index: item,
          alignment: alignment,
          targetRectResolver: target,
        ),
      );
      // שורה ארוכה נבנית מקטע לכל פריים, ועד שהושלמה אין מיקום להתאמה.
      await WidgetsBinding.instance.endOfFrame;
      final pixels = _itemScrollController.scrollController;
      if (target == null || pixels == null || !isCurrent()) return;
      if (await longLinesBuilt(
            scrollController: pixels,
            isCurrent: isCurrent,
          ) &&
          isCurrent() &&
          _itemScrollController.isAttached) {
        _itemScrollController.jumpTo(
          index: item,
          alignment: alignment,
          targetRectResolver: target,
        );
      }
    });
  }

  Widget _buildExpansionTile(Link link) {
    final instanceKey = buildSelectedLinkInstanceKey(link);
    final contentKey = buildSelectedLinkContentKey(link);
    final restoredExpanded = PageStorage.maybeOf(
      context,
    )?.readState(context, identifier: instanceKey) as bool?;
    final isExpanded = _expanded[instanceKey] ?? restoredExpanded ?? false;
    final density = AppDensity.of(context);
    return ExpansionTile(
      // אין צורך לשמור ב-PageStorage מצב נפרד לכל פתיחה כפויה.
      key: _forcedOpen.containsKey(instanceKey)
          ? ValueKey((instanceKey, _forcedOpen[instanceKey]))
          : PageStorageKey(instanceKey),
      initiallyExpanded: isExpanded,
      maintainState: true,
      showTrailingIcon: false,
      // ברירת המחדל של ExpansionTile היא גבול עליון *וגם* תחתון בעובי 1.0
      // לוגי — קו כפול בין שני פריטים פתוחים. תחתון בלבד בעובי 0 (hairline),
      // כעובי ה-Divider שבפאנל המפרשים.
      shape: Border(
        bottom: BorderSide(color: Theme.of(context).dividerColor, width: 0),
      ),
      leading: ExpandingChevron(
        isExpanded: isExpanded,
        style: ExpandingChevronStyle.tree,
        size: 20,
        color: Theme.of(context).colorScheme.onSurfaceVariant,
      ),
      title: BlocBuilder<SettingsBloc, SettingsState>(
        buildWhen: SettingsState.changedForReader,
        builder: (context, settingsState) {
          String displayTitle = utils.getTitleFromPath(link.path2);
          if (settingsState.replaceHolyNames) {
            displayTitle = utils.replaceHolyNames(
              displayTitle,
              style: settingsState.holyNameStyle,
            );
          }
          return Text(
            displayTitle,
            style: TextStyle(
              fontSize: settingsState.commentatorsFontSize - 2,
              fontWeight: FontWeight.bold,
              fontVariations: AppFonts.boldFontVariations(
                settingsState.commentatorsFontFamily,
              ),
              fontFamily: AppFonts.renderFontFamily(
                settingsState.commentatorsFontFamily,
              ),
            ),
          );
        },
      ),
      subtitle: BlocBuilder<SettingsBloc, SettingsState>(
        buildWhen: SettingsState.changedForReader,
        builder: (context, settingsState) {
          // קישור עם עוגן-מילה: אות הסימון שבגוף הטקסט מוצגת לפני ההפניה.
          final marker = widget.showAnchorMarkers && link.anchorStart != null
              ? anchorMarkerText(link)
              : null;
          String withMarker(String reference) => marker == null
              ? reference
              : anchoredLinkTitle(link, marker, reference);
          final rawFallback = settingsState.replaceHolyNames
              ? utils.replaceHolyNames(
                  link.fallbackDisplayReference,
                  style: settingsState.holyNameStyle,
                )
              : link.fallbackDisplayReference;

          if (!isExpanded) {
            return Text(
              withMarker(rawFallback),
              style: TextStyle(
                fontSize: settingsState.commentatorsFontSize - 4,
                fontWeight: FontWeight.normal,
                fontFamily: AppFonts.renderFontFamily(
                  settingsState.commentatorsFontFamily,
                ),
                color: Theme.of(context).colorScheme.onSurface.withAlpha(128),
              ),
            );
          }

          return FutureBuilder<String>(
            future: link.displayReference,
            initialData: rawFallback,
            builder: (context, snapshot) {
              String displaySubtitle = withMarker(
                snapshot.data ?? rawFallback,
              );
              if (settingsState.replaceHolyNames) {
                displaySubtitle = utils.replaceHolyNames(
                  displaySubtitle,
                  style: settingsState.holyNameStyle,
                );
              }
              return Text(
                displaySubtitle,
                style: TextStyle(
                  fontSize: settingsState.commentatorsFontSize - 4,
                  fontWeight: FontWeight.normal,
                  fontFamily: AppFonts.renderFontFamily(
                    settingsState.commentatorsFontFamily,
                  ),
                  color: Theme.of(context).colorScheme.onSurface.withAlpha(128),
                ),
              );
            },
          );
        },
      ),
      onExpansionChanged: (isExpanded) {
        // כשל נשאר מוצג עד פתיחה מפורשת נוספת, בלי לולאת retry ברקע.
        if (isExpanded &&
            (!_contentCache.containsKey(contentKey) ||
                _failedContentKeys.contains(contentKey))) {
          _cacheLinkContent(contentKey, link);
        }

        // עדכון מצב ההרחבה עם setState בטוח - דוחה עד אחרי הבנייה
        if (_expanded[instanceKey] != isExpanded) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) {
              setState(() {
                _expanded[instanceKey] = isExpanded;
              });
            }
          });
        }
      },
      children: [
        if (isExpanded)
          Padding(
            padding: EdgeInsets.symmetric(
              horizontal: 16.0,
              vertical: density.spacing(AppTokens.spaceSM),
            ),
            child: AppFutureBuilder<String>(
              future: _contentCache[contentKey],
              // קישור פתוח שנבנה מחדש בגלילה: שלד טעינה מקצר אותו לפריים אחד,
              // והגדילה אחריו דוחפת את הרשימה.
              initialData: _loadedContent[contentKey],
              // צומת פוקוס לכל קישור; מתחדש יחד עם מפתח ה-SelectionArea.
              builder: (context, content) => KeepSelectionOnWindowBlurFocus(
                key: ValueKey(_selectionRevision),
                builder: (focusNode) =>
                    _buildLinkContent(content, link, focusNode),
              ),
              errorBuilder: (context, error) =>
                  BlocBuilder<SettingsBloc, SettingsState>(
                    buildWhen: SettingsState.changedForReader,
                    builder: (context, settingsState) {
                      return Text(
                        'שגיאה בטעינת התוכן: $error',
                        style: TextStyle(
                          color: Theme.of(context).colorScheme.error,
                          fontSize: settingsState.commentatorsFontSize,
                        ),
                      );
                    },
                  ),
            ),
          ),
      ],
    );
  }

  void _cacheLinkContent(String key, Link link) {
    final pending = link.content;
    _failedContentKeys.remove(key);
    _loadedContent.remove(key);
    _contentCache[key] = pending;
    void failed() {
      if (identical(_contentCache[key], pending)) _failedContentKeys.add(key);
    }

    // פינוי מיידי היה מציג future=null אם הכשל הקדים את פריים ההרחבה.
    pending.then<void>((value) {
      if (identical(_contentCache[key], pending)) _loadedContent[key] = value;
      if (value.startsWith('שגיאה')) failed();
    }, onError: (Object _) => failed());
  }

  Widget _buildLinkContent(String content, Link link, FocusNode focusNode) {
    if (content.isEmpty) {
      return BlocBuilder<SettingsBloc, SettingsState>(
        buildWhen: SettingsState.changedForReader,
        builder: (context, settingsState) {
          return Text(
            'אין תוכן זמין',
            style: TextStyle(
              color: Theme.of(context).colorScheme.onSurface.withAlpha(150),
              fontSize: settingsState.commentatorsFontSize,
            ),
          );
        },
      );
    }

    final bodyKey = GlobalObjectKey(focusNode);
    _bodyKeys[link] = WeakReference(bodyKey);
    // בחירה מהמצביע (עכבר, אצבע) וגם מסיום גרירת עט (PenSelectionGestures).
    void onSelectionChanged(SelectedContent? selection) {
      // עדכון מעקב כיוון הגרירה (ל-RtlSelectionShortcuts).
      trackRtlSelection(selection?.plainText);
      // שינוי בחירה זמני בזמן priming — לא לעבד.
      if (rtlSelectionPriming) return;
      if (selection != null && selection.plainText.isNotEmpty) {
        widget.selectionSyncController?.activate(_selectionOwner);
        _savedSelectedText = selection.plainText;
        _savedSelectedLink = link;
      } else if (selection == null || selection.plainText.trim().isEmpty) {
        widget.selectionSyncController?.clear(_selectionOwner);
        _savedSelectedText = null;
        _savedSelectedLink = null;
      }
    }

    final instanceKey = buildSelectedLinkInstanceKey(link);
    String? selectionForThisLink() {
      final selectedLink = _savedSelectedLink;
      return selectedLink != null &&
              buildSelectedLinkInstanceKey(selectedLink) == instanceKey
          ? _savedSelectedText
          : null;
    }

    // יירוט Ctrl+C ממוקם *מעל* ה-SelectionArea — שם מנגנון ה-override של
    // CopySelectionTextIntent מאתר אותו (מתחתיו הוא נשאר בלתי-נראה).
    return SelectionCopyShortcuts(
      onCopy: () => ContextMenuUtils.copyFormattedText(
        context: context,
        savedSelectedText: _savedSelectedText,
        fontSize: widget.fontSize,
        link: _savedSelectedLink,
        copyProfile: widget.copyDisplayProfile,
      ),
      child: RtlSelectionShortcuts(
        child: SelectedTextDragRegion(
          selectedText: () =>
              _savedSelectedLink?.contentIdentityKey == link.contentIdentityKey
              ? _savedSelectedText
              : null,
          captureContent: (text) {
            final selection = CommentarySelectionTracker.selectionIn(bodyKey);
            final renderSettings = RenderSettings.fromProfile(
              widget.displayProfile,
            );
            return ContextMenuUtils.captureFormattedTextDrag(
              context: context,
              plainText: text,
              fontSize: widget.fontSize,
              link: link,
              copyProfile: widget.copyDisplayProfile,
              guard: () => buildCommentaryCopyGuard(
                [link],
                selectionOf: (_) => selection,
                countUnmapped: true,
                renderSettings: renderSettings,
              ),
            );
          },
          child: DragPreservingSelectionArea(
            key: ValueKey(
              'selected_link_${instanceKey}_$_selectionRevision',
            ),
            focusNode: focusNode,
            contextMenuBuilder: (context, selectableRegionState) {
              return const SizedBox.shrink();
            },
            onSelectionChanged: onSelectionChanged,
            child: PenSelectionGestures(
              onSelectionChanged: onSelectionChanged,
              child: AppContextMenuRegion(
                // ריחוף מקדים את טעינת קישורי קטע היעד, כדי שהתפריט ייבנה עם
                // נתונים מוכנים. הלחיצה הימנית מכסה מגע/עט, שאין בהם ריחוף.
                onHoverEnter: () =>
                    TargetLineLinksService.instance.prefetchOnHover(link),
                onSecondaryTapDown: (_) =>
                    TargetLineLinksService.instance.prefetch(link),
                // לכל קישור אזור בחירה משלו. שימור תלוי בבחירה של אותו מופע.
                shouldPreserveSelectionOnSecondaryTap: (globalPosition) {
                  final selected = selectionForThisLink();
                  if (selected == null || selected.isEmpty) return false;
                  final root = context.findRenderObject();
                  if (root == null) return true; // סלחני
                  return clickIsOnSelectionWithinArea(
                        root: root,
                        globalPosition: globalPosition,
                        selectedText: selected,
                      ) ??
                      true; // לא הוכרע — סלחני
                },
                menuBuilder: (menuCtx, _) {
                  final selected = selectionForThisLink();
                  return ContextMenuUtils.buildCommentaryContextMenu(
                    context: menuCtx,
                    link: link,
                    onReportLinkTarget: widget.reportActionForLink?.call(
                      menuCtx,
                      link,
                    ),
                    openBookCallback: widget.openBookCallback,
                    fontSize: widget.fontSize,
                    displayProfile: widget.displayProfile,
                    copyDisplayProfile: widget.copyDisplayProfile,
                    savedSelectedText: selected,
                    onNavigateToLink: _navigateToLink,
                    onCopySelected: () => ContextMenuUtils.copyFormattedText(
                      context: menuCtx,
                      savedSelectedText: selected,
                      fontSize: widget.fontSize,
                      link: link,
                      copyProfile: widget.copyDisplayProfile,
                    ),
                    onCopySelectedWithoutNikud: () =>
                        ContextMenuUtils.copyFormattedText(
                          context: menuCtx,
                          savedSelectedText: selected,
                          fontSize: widget.fontSize,
                          link: link,
                          copyProfile: widget.copyDisplayProfile,
                          removeNikud: true,
                        ),
                  );
                },
                child: MiddleClickOpen(
                  onMiddleClick: () =>
                      ContextMenuUtils.openLinkTargetInBackground(
                        context,
                        link,
                      ),
                  child: _KeyboardActivatableItem(
                    // הקשה על קישור פנימי מנווטת ליעד שלו, לא ליעד הקטע.
                    onActivate: () {
                      if (_anchorHandledTap) {
                        _anchorHandledTap = false;
                        return;
                      }
                      _navigateToLink(link);
                    },
                    // Enter על פריט ממוקד: אין עוגן שנלחץ, ולכן אין מה לדלג עליו.
                    onKeyboardActivate: () => _navigateToLink(link),
                    child: Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(12.0),
                      child: _buildHighlightedText(content, link, bodyKey),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildHighlightedText(String content, Link link, GlobalKey bodyKey) {
    return BlocBuilder<SettingsBloc, SettingsState>(
      buildWhen: SettingsState.changedForReader,
      builder: (context, settingsState) {
        // חיפוש בתוכן - בדיקה אם הקישור הזה מכיל תוצאות
        String searchText = '';
        if (_searchQuery.isNotEmpty && _searchInContent) {
          final instanceKey = buildSelectedLinkInstanceKey(link);
          if (_linksWithSearchResults.contains(instanceKey)) {
            searchText = _searchQuery;
          }
        }

        // מעבירים HTML גולמי ל-SmartTextWidget (כמו במפרשים) כדי ש-<br>
        // ומבני HTML אחרים יעובדו; הסרת התגים מראש איבדה את מעברי השורה.
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            CommentarySelectionTracker(
              key: bodyKey,
              child: FutureBuilder<CommentaryNotesByLine>(
                future: _personalNotesFor(link),
                builder: (context, snapshot) => PanelAnchoredText(
                  link: link,
                  html: utils.normalizeHtmlWhitespaceEntities(content),
                  settings: buildSelectedLinkRenderSettings(
                    settingsState: settingsState,
                    displayProfile: widget.displayProfile,
                    searchText: searchText,
                  ),
                  enabled: widget.displayProfile.showAnchorMarkers,
                  openBookCallback: widget.openBookCallback,
                  onAnchorActivated: () => _anchorHandledTap = true,
                  personalNotesByLine:
                      snapshot.connectionState == ConnectionState.done
                      ? snapshot.data ?? const {}
                      : const {},
                ),
              ),
            ),
            LaazCommentarySubBlock(link: link),
          ],
        );
      },
    );
  }
}

/// פריט ברשימה שנפתח בהקשה: מקבל פוקוס ב-Tab, Enter פותח אותו, קורא מסך
/// מכריז עליו ככפתור, ופוקוס מקלדת מסומן בטבעת (לא אחרי לחיצת עכבר).
class _KeyboardActivatableItem extends StatefulWidget {
  final VoidCallback onActivate;
  final VoidCallback onKeyboardActivate;
  final Widget child;

  const _KeyboardActivatableItem({
    required this.onActivate,
    required this.onKeyboardActivate,
    required this.child,
  });

  @override
  State<_KeyboardActivatableItem> createState() =>
      _KeyboardActivatableItemState();
}

class _KeyboardActivatableItemState extends State<_KeyboardActivatableItem> {
  bool _focusVisible = false;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      onTap: widget.onKeyboardActivate,
      child: FocusableActionDetector(
        onShowFocusHighlight: (visible) =>
            setState(() => _focusVisible = visible),
        actions: {
          ActivateIntent: CallbackAction<ActivateIntent>(
            onInvoke: (_) {
              widget.onKeyboardActivate();
              return null;
            },
          ),
        },
        child: DecoratedBox(
          position: DecorationPosition.foreground,
          decoration: _focusVisible
              ? AppSurfaces.focusRingDecoration(Theme.of(context).colorScheme)
              : const BoxDecoration(),
          child: GestureDetector(onTap: widget.onActivate, child: widget.child),
        ),
      ),
    );
  }
}
