import 'dart:async';

import 'package:otzaria/navigation/side_panels/content_covered.dart';
import 'package:otzaria/theme/app_density.dart';
import 'package:otzaria/book_common/view/commentators_tab_top_bar.dart';
import 'package:otzaria/book_common/view/commentary_search_pane.dart';
import 'package:otzaria/book_common/view/commentators_side_pane.dart';
import 'package:flutter/material.dart';
import 'package:otzaria/widgets/layout/side_pane_specs.dart';
import 'package:flutter/services.dart';
import 'package:otzaria_icons/otzaria_icons.dart';
import 'package:otzaria/models/link_types.dart';
import 'package:otzaria/models/links.dart';
import 'package:otzaria/library/hidden/hidden_library_store.dart';
import 'package:otzaria/pdf_book/utils/pdf_commentary_visibility.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:otzaria/tabs/bloc/tabs_bloc.dart';
import 'package:otzaria/bookmarks/bloc/bookmark_bloc.dart';
import 'package:otzaria/core/focus_repository.dart';
import 'package:otzaria/core/messages/notes_messages.dart';
import 'package:otzaria/core/ui_snack.dart';
import 'package:otzaria/tabs/models/pdf_commentators_tab.dart';
import 'package:otzaria/pdf_book/view/pdf_commentary_panel.dart';
import 'package:otzaria/book_common/utils/commentary_search_utils.dart';
import 'package:otzaria/book_common/utils/commentary_type_filter.dart';
import 'package:otzaria/book_common/utils/reading_font_size.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/data/repository/data_repository.dart';
import 'package:otzaria/utils/text/ref_helper.dart';
import 'package:otzaria/utils/text/text_manipulation.dart' as utils;
import 'package:otzaria/utils/navigation/open_book.dart';
import 'package:otzaria/utils/file/page_converter.dart';
import 'package:otzaria/pdf_book/utils/pdf_spread_layout.dart';
import 'package:otzaria/models/pdf_headings.dart';
import 'package:positioned_sliver_list/positioned_list.dart';
import 'package:otzaria/book_common/models/commentator_group.dart';
import 'package:otzaria/book_common/utils/commentator_group_builder.dart';
import 'package:otzaria/book_common/utils/default_commentators.dart';
import 'package:otzaria/widgets/lists/commentators_selection_panel.dart';
import 'package:otzaria/settings/settings_exports.dart';
import 'package:otzaria/text_display/text_display_exports.dart';
import 'package:otzaria/text_display/view/text_display_bar_button.dart';
import 'package:otzaria/settings/services/per_book_settings_service.dart';
import 'package:otzaria/book_common/utils/category_settings_utils.dart';
import 'package:otzaria/widgets/lists/nav_tree_tile.dart';
import 'package:otzaria/widgets/navigation/app_top_bar.dart';
import 'package:otzaria/widgets/navigation/nav_panel_search.dart';
import 'package:otzaria/widgets/navigation/nav_side_panel.dart';
import 'package:otzaria/widgets/widgets_exports.dart';
import 'package:otzaria/widgets/navigation/responsive_action_bar.dart';
import 'package:otzaria/widgets/layout/reading_area_width.dart';
import 'package:otzaria/theme/app_motion.dart';
import 'package:otzaria/theme/app_tokens.dart';
import 'package:otzaria/workspaces/workspace_scope.dart';

/// ערך מיוחד ל-_selectedParagraphIdx שמשמעו "כל הכותרת" (כל המפרשים בקטע),
/// במקביל ל-_kAllChapter בכרטסיית הטקסט.
const int _kAllPara = -1;

/// מסך כרטסיית המפרשים של PDF — עצמאי לחלוטין, כמו CommentatorsTabScreen.
/// רוחב חלונית הניווט בכרטיסיית המפרשים.
final double _kNavPaneWidth =
    SidePaneSpecs.pdfCommentatorsTabNav.fixedPaneWidth!;

/// פסקאות (שורות טקסט לא-ריקות) בתוך הכותרת [headingIdx]; לכל היותר [limit].
@visibleForTesting
List<({int lineIdx, String text})> headingParagraphs(
  List<String> lines,
  List<MapEntry<String, int>> headings,
  int headingIdx, {
  int? limit,
}) {
  if (headingIdx >= headings.length) return const [];
  final start = headings[headingIdx].value;
  final headingText = headings[headingIdx].key.trim();
  final end = headingIdx + 1 < headings.length
      ? headings[headingIdx + 1].value - 1
      : lines.length - 1;
  final result = <({int lineIdx, String text})>[];
  for (int i = start; i <= end && i < lines.length; i++) {
    if (result.length == limit) break;
    final clean = utils.stripHtmlIfNeeded(lines[i]).trim();
    if (i == start && clean == headingText) {
      continue;
    }
    if (clean.isNotEmpty) result.add((lineIdx: i, text: clean));
  }
  return result;
}

class PdfCommentatorsTabScreen extends StatefulWidget {
  final PdfCommentatorsTab tab;

  const PdfCommentatorsTabScreen({super.key, required this.tab});

  @override
  State<PdfCommentatorsTabScreen> createState() =>
      _PdfCommentatorsTabScreenState();
}

class _PdfCommentatorsTabScreenState extends State<PdfCommentatorsTabScreen>
    with SingleTickerProviderStateMixin, AutomaticKeepAliveClientMixin {
  /// מאגר הפוקוס של החלון; נשמר כאן כי ב-dispose אסור לחפש ב-context.
  late final FocusRepository _focus;

  // שומר את ה-State חי כשהטאב יוצא מתחום ה-PageView, כדי שבחירת הכותרת/פסקה
  // לא תאבד במעבר לטאב אחר וחזרה.
  @override
  bool get wantKeepAlive => true;

  List<MapEntry<String, int>>? _sortedHeadings;
  int _headingIdx = 0;
  int _headingSelectionVersion = 0;
  int get _selectedHeadingIdx => _headingIdx;

  /// בחירת המשתמש נרשמת גם בטאב, כדי שהשחזור וההיסטוריה ייפתחו בה.
  set _selectedHeadingIdx(int idx) {
    final version = ++_headingSelectionVersion;
    _headingIdx = idx;
    final headings = _sortedHeadings;
    if (headings == null || idx < 0 || idx >= headings.length) return;
    final source = widget.tab.sourceTab;
    final heading = headings[idx];
    source.currentTitle.value = heading.key;
    _pdfPageForHeading(source.book, heading.value).then((page) {
      if (page != null && mounted && version == _headingSelectionVersion) {
        source.pageNumber = page;
      }
    });
  }

  int _selectedParagraphIdx = 0;
  List<String>? _textLines;

  // ריבוי-בחירה ב'ניווט' (Ctrl+לחיצה): מספרי שורות נוספים להצגת מפרשים מעבר
  // לטווח הראשי. ריק = בחירה יחידה רגילה. מתאפס בכל ניווט רגיל.
  final Set<int> _extraLines = <int>{};

  final _searchController = TextEditingController();
  final _searchFocusNode = FocusNode();
  final _navSearchController = TextEditingController();
  final _totalResultsNotifier = ValueNotifier<int>(0);
  final _currentIdxNotifier = ValueNotifier<int>(0);
  final _searchSnippetsNotifier = ValueNotifier<List<CommentarySearchSnippet>>(
    [],
  );
  final _typeSelection = CommentaryTypeSelection();
  final _panelKey = GlobalKey<PdfCommentaryPanelState>();
  final Set<int> _expandedHeadings = {};

  // גלילת רשימת הניווט לכותרת הנבחרת בעת פתיחת הפאנל/מעבר ללשונית הניווט.
  final ItemScrollController _navScrollController = ItemScrollController();

  /// סרגל 3 הלשוניות בפאנל הצד (זהה לכרטיסיית הטקסט): ניווט / מפרשים / חיפוש
  late final TabController _navTabController;

  /// פעולות החיפוש של לשוניות החלונית — מוזנות לסרגל שבסרגל העליון.
  final NavPanelSearchHost _searchHost = NavPanelSearchHost();
  static const int _commentatorsTabIndex = 1;
  static const int _searchTabIndex = 2;

  /// האם חלונית הניווט פתוחה בלחיצה (דוחקת את התוכן).
  bool _navPaneOpen = false;
  final _navPeek = NavPanelPeekController();

  /// קבוצות המפרשים ללשונית הבחירה (נטענות מתוך links של ה-sourceTab)
  List<CommentatorGroup> _commentatorGroups = [];
  PdfCommentaryVisibility? _visibility =
      const HiddenLibraryStore().load().isEmpty
      ? PdfCommentaryVisibility.empty()
      : null;
  StreamSubscription<void>? _hiddenSelectionSubscription;
  StreamSubscription<SettingsState>? _fontSettingsSubscription;
  int _fontSizeRevision = 0;
  StreamSubscription<SettingsState>? _bookSortOrderSubscription;
  int _visibilityLoadGeneration = 0;
  final _visibleLinksCache = PdfCommentaryVisibleLinksCache();

  /// משקף את מצב "הכל מורחב" מתוך PdfCommentaryPanel (לכפתור כיווץ/הרחבה בסרגל).
  final _allExpandedInChild = ValueNotifier<bool>(true);

  /// עקיפת התצוגה של הכרטיסייה (זמנית, אינה נשמרת). החרגות התנ"ך אינן
  /// חלות כאן: תוכן הכרטיסייה הוא מפרשים, ואינו תנ"ך.
  final _displayOverride = ValueNotifier<TextDisplayPatch>(
    TextDisplayPatch.empty,
  );

  TextDisplayProfile _baseProfile(BuildContext context, TextDisplaySlot slot) =>
      context.read<SettingsBloc>().state.textDisplayPolicy.resolve(slot);

  /// הפרופיל הגלובלי של [slot] עם עקיפת הכרטיסייה.
  TextDisplayProfile _profileFor(BuildContext context, TextDisplaySlot slot) =>
      _displayOverride.value.applyTo(
        context.select(
          (SettingsBloc bloc) => bloc.state.textDisplayPolicy.resolve(slot),
        ),
      );

  TextDisplayProfile get _commentaryProfile => _displayOverride.value.applyTo(
    _baseProfile(context, TextDisplaySlot.commentaryDisplay),
  );

  void _toggleRemoveNikud() {
    final remove = !_commentaryProfile.removeNikud;
    _displayOverride.value = _displayOverride.value.merge(
      TextDisplayPatch(
        nikud: remove ? MarkVisibility.hide : MarkVisibility.show,
      ),
    );
  }

  Widget _buildDisplayPanel(BuildContext context) => ValueListenableBuilder(
    valueListenable: _displayOverride,
    builder: (context, override, _) {
      final base = _baseProfile(context, TextDisplaySlot.commentaryDisplay);
      final current = override.applyTo(base);
      return TextDisplayPopupPanel(
        viewLabel: 'כרטיסיית מפרשים',
        sections: [
          TextDisplaySection(
            title: 'מפרשים',
            profile: current,
            onChanged: (next) => _displayOverride.value = override.merge(
              next.toPatch().pruneAgainst(current),
            ),
          ),
        ],
        footer: 'השינויים חלים על כרטיסייה זו בלבד',
        onReset: override.isEmpty
            ? null
            : () => _displayOverride.value = TextDisplayPatch.empty,
      );
    },
  );

  bool get _isNavigationReady =>
      _sortedHeadings != null && _sortedHeadings!.isNotEmpty;

  @override
  void initState() {
    super.initState();
    _focus = FocusRepository.of(context);
    final settingsBloc = context.read<SettingsBloc>();
    var defaultFontSize = settingsBloc.state.commentatorsFontSize;
    _fontSettingsSubscription = settingsBloc.stream.listen((settings) {
      if (settings.commentatorsFontSize == defaultFontSize) return;
      defaultFontSize = settings.commentatorsFontSize;
      _fontSizeRevision++;
      setState(() => widget.tab.commentatorsFontSize = defaultFontSize);
    });
    unawaited(_loadCommentaryFontSize());
    _displayOverride.addListener(() => setState(() {}));
    _navTabController = AppTabController(
      length: 3,
      vsync: this,
    );
    _navTabController.addListener(_handleTabChanged);
    _initHeadings();
    widget.tab.sourceTab.currentTitle.addListener(_syncWithSourceTab);
    _ensureDataLoaded();
    _loadTextContent();
    _loadCommentatorGroups();
    _hiddenSelectionSubscription = const HiddenLibraryStore().visibilityChanges
        .listen((_) => _refreshVisibility());
    final settings = context.read<SettingsBloc>();
    var previousSortOrder = settings.state.bookSortOrder;
    _bookSortOrderSubscription = settings.stream.listen((state) {
      if (!mounted || previousSortOrder == state.bookSortOrder) return;
      previousSortOrder = state.bookSortOrder;
      _loadCommentatorGroups();
    });

    // ממקד את חלונית המפרשים כשהטאב הופך פעיל (מעבר טאב) כדי שגלילה עם
    // החיצים תעבוד מיד בלי לחיצה.
    _focus.registerTabContentFocusRequester(
      widget.tab,
      () => _panelKey.currentState?.requestScrollFocus(),
    );
  }

  /// מרענן את הדגשת כפתורי הסרגל בעת מעבר לשונית, וממקד את שדה החיפוש.
  void _handleTabChanged() {
    if (!mounted) return;
    _searchHost.activeTab = _navTabController.index;
    setState(() {});
    if (_navTabController.indexIsChanging) return;
    if (_navTabController.index == _searchTabIndex) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _searchFocusNode.requestFocus();
      });
    } else if (_navTabController.index == 0) {
      // לשונית הניווט: גלילה לכותרת הנבחרת.
      _scrollNavToSelectedHeading();
      _focusNavigationSearch();
    }
  }

  /// אינדקסי הכותרות המוצגות בלשונית הניווט, מסוננים לפי שאילתת החיפוש.
  List<int> _navFilteredIndices(String query) {
    final headings = _sortedHeadings;
    if (headings == null) return const [];
    final q = query.trim();
    final all = List<int>.generate(headings.length, (i) => i);
    if (q.isEmpty) return all;
    return all.where((i) => headings[i].key.contains(q)).toList();
  }

  /// גוללת את רשימת הניווט לכותרת הנבחרת. ה-BlocListener/פתיחת הפאנל לא
  /// מבצעים זאת לבדם, ולכן יש לקרוא לכך בעת פתיחה ומעבר ללשונית.
  void _scrollNavToSelectedHeading() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_navScrollController.isAttached) return;
      final headingIdx = _navFilteredIndices(
        _navSearchController.text,
      ).indexOf(_selectedHeadingIdx);
      if (headingIdx < 0) return;
      // +1: פריט 0 הוא הכותרת הראשית.
      final index = headingIdx + 1;
      AppMotion.scroll(
        context,
        AppTokens.animPanelSlide,
        animate: (duration) => _navScrollController.scrollTo(
          index: index,
          alignment: 0.4,
          duration: duration,
          curve: Curves.easeInOut,
        ),
        jump: () => _navScrollController.jumpTo(index: index, alignment: 0.4),
      );
    });
  }

  @override
  void didUpdateWidget(covariant PdfCommentatorsTabScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.tab, widget.tab)) {
      unawaited(_loadCommentaryFontSize());
    }
    if (oldWidget.tab.sourceTab != widget.tab.sourceTab) {
      _headingSelectionVersion++;
      oldWidget.tab.sourceTab.currentTitle.removeListener(_syncWithSourceTab);
      widget.tab.sourceTab.currentTitle.addListener(_syncWithSourceTab);
      _syncWithSourceTab();
    }
  }

  Future<void> _loadCommentaryFontSize() async {
    final revision = ++_fontSizeRevision;
    final tab = widget.tab;
    if (tab.commentatorsFontSize != null) return;
    final settings = context.read<SettingsBloc>().state;
    if (!settings.enablePerBookSettings) {
      tab.commentatorsFontSize = settings.commentatorsFontSize;
      return;
    }
    final saved = await PdfBookPerBookSettings.load(
      tab.sourceTab.book,
      workspaceId: activeWorkspaceIdOf(context),
    );
    if (!mounted ||
        revision != _fontSizeRevision ||
        !identical(tab, widget.tab) ||
        !context.read<SettingsBloc>().state.enablePerBookSettings) {
      return;
    }
    setState(
      () => tab.commentatorsFontSize =
          (saved?.commentatorsFontSize ?? settings.commentatorsFontSize).clamp(
            10.0,
            40.0,
          ),
    );
  }

  Future<void> _changeCommentaryFontSize([double? delta]) async {
    final settings = context.read<SettingsBloc>().state;
    final tab = widget.tab;
    final current = tab.commentatorsFontSize ?? settings.commentatorsFontSize;
    final next = delta == null
        ? settings.commentatorsFontSize
        : stepReadingFontSize(current, delta, min: 10, max: 40);
    if (delta != null && next == current) return;
    _fontSizeRevision++;
    setState(() => tab.commentatorsFontSize = next);
    if (!settings.enablePerBookSettings) return;
    await PdfBookPerBookSettings(commentatorsFontSize: next).save(
      tab.sourceTab.book,
      clearCommentatorsFontSize: next == settings.commentatorsFontSize,
      workspaceId: activeWorkspaceIdOf(context),
    );
  }

  void _initHeadings() {
    final headings = widget.tab.sourceTab.pdfHeadings?.getSortedHeadings();
    if (headings == null || headings.isEmpty) return;
    _sortedHeadings = headings;
    final currentTitle = widget.tab.sourceTab.currentTitle.value;
    final selection = _resolveTitleSelection(headings, currentTitle);
    _headingIdx = selection.firstIdx >= 0 ? selection.firstIdx : 0;
    _selectedParagraphIdx = _kAllPara;
    _extraLines
      ..clear()
      ..addAll(_spreadExtraLines(selection));
  }

  void _syncWithSourceTab() {
    if (!mounted) return;

    final headings = widget.tab.sourceTab.pdfHeadings?.getSortedHeadings();
    final currentTitle = widget.tab.sourceTab.currentTitle.value;
    if (currentTitle == _sortedHeadings?.elementAtOrNull(_headingIdx)?.key) {
      return;
    }
    _headingSelectionVersion++;
    var nextSelectedHeadingIdx = _selectedHeadingIdx;
    var selection = (firstIdx: nextSelectedHeadingIdx, secondIdx: -1);

    if (headings != null && headings.isNotEmpty) {
      _sortedHeadings = headings;
      selection = _resolveTitleSelection(headings, currentTitle);
      if (selection.firstIdx >= 0) {
        nextSelectedHeadingIdx = selection.firstIdx;
      }
    }

    setState(() {
      _headingIdx = nextSelectedHeadingIdx;
      _selectedParagraphIdx = _kAllPara;
      _extraLines
        ..clear()
        ..addAll(_spreadExtraLines(selection));
    });
  }

  /// מזהה את בחירת הכותרת עבור [title]. מנסה תחילה התאמה מלאה (כדי לא לפצל
  /// בטעות כותרת חוקית שמכילה מקף ארוך), ורק אחריה מזהה ספירייד — פיצול לשתי
  /// כותרות קיימות. [secondIdx] >= 0 רק בספירייד אמיתי. [firstIdx] = -1 כשאין
  /// התאמה כלל.
  ({int firstIdx, int secondIdx}) _resolveTitleSelection(
    List<MapEntry<String, int>> headings,
    String title,
  ) {
    final full = headings.indexWhere((e) => e.key == title);
    if (full >= 0) return (firstIdx: full, secondIdx: -1);
    final known = headings.map((e) => e.key).toSet();
    final split = pdfSplitSpreadTitleByKnown(title, known);
    if (split == null) return (firstIdx: -1, secondIdx: -1);
    return (
      firstIdx: headings.indexWhere((e) => e.key == split.first),
      secondIdx: headings.indexWhere((e) => e.key == split.second),
    );
  }

  /// בתצוגת ספר — שורות העמוד השני בספירייד (עד [secondIdx]), כדי שמפרשי שני
  /// העמודים יוצגו יחד עם הטווח הראשי. בעמוד יחיד מחזיר רשימה ריקה.
  List<int> _spreadExtraLines(({int firstIdx, int secondIdx}) selection) {
    if (selection.firstIdx < 0 || selection.secondIdx <= selection.firstIdx) {
      return const [];
    }
    final lines = <int>[];
    for (int i = selection.firstIdx; i <= selection.secondIdx; i++) {
      lines.addAll(_linesForNavItem(i, _kAllPara));
    }
    return lines;
  }

  void _openSearchPanel() {
    setState(() => _navPaneOpen = true);
    _navTabController.animateTo(_searchTabIndex);
    // The tab listener focuses the field only when the tab changes.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _searchFocusNode.requestFocus();
    });
  }

  void _openCommentatorsTab() {
    setState(() => _navPaneOpen = true);
    _navTabController.animateTo(_commentatorsTabIndex);
  }

  /// ניווט לכותרת הקודמת (כל הכותרת) — מקביל ל"הפרק הקודם" בכרטיסיית הטקסט.
  void _navigateToPrevHeading() {
    if (!_isNavigationReady || _selectedHeadingIdx <= 0) return;
    setState(() {
      _selectedHeadingIdx--;
      _selectedParagraphIdx = _kAllPara;
      _expandedHeadings.add(_selectedHeadingIdx);
      _extraLines.clear();
    });
  }

  /// ניווט לכותרת הבאה (כל הכותרת) — מקביל ל"הפרק הבא" בכרטיסיית הטקסט.
  void _navigateToNextHeading() {
    final headings = _sortedHeadings;
    if (!_isNavigationReady ||
        headings == null ||
        _selectedHeadingIdx + 1 >= headings.length) {
      return;
    }
    setState(() {
      _selectedHeadingIdx++;
      _selectedParagraphIdx = _kAllPara;
      _expandedHeadings.add(_selectedHeadingIdx);
      _extraLines.clear();
    });
  }

  Future<void> _loadTextContent() async {
    final tab = widget.tab.sourceTab;
    try {
      final library = await DataRepository.instance.library;
      final textBook =
          library.getCompanionBook(tab.book, TextBook) as TextBook?;
      if (textBook == null || !mounted) return;
      final text = await textBook.text;
      if (!mounted) return;
      setState(() {
        _textLines = text.split('\n');
      });
    } catch (e) {
      debugPrint('שגיאה בטעינת תוכן טקסט: $e');
    }
  }

  /// בשחזור מהפעלה קודמת ה-sourceTab נבנה מחדש וריק — אין מסך PDF חי שמילא
  /// אותו. כאן נטענים ה-headings וה-links בעצמנו אם הם חסרים, כדי שהכרטיסייה
  /// תהיה עצמאית לחלוטין (כמו כרטיסיית הטקסט). בפתיחה רגילה הנתונים כבר קיימים
  /// ולכן זה no-op.
  Future<void> _ensureDataLoaded() async {
    final tab = widget.tab.sourceTab;

    if (tab.pdfHeadings == null) {
      final headings = await PdfHeadings.loadFromDatabase(
        tab.book.title,
        categoryId: tab.book.categoryId,
        filePath: tab.book.filePath,
        preferSource: tab.book.source,
      );
      if (!mounted) return;
      if (headings != null) {
        tab.pdfHeadings = headings;
        _initHeadings();
        setState(() {});
      }
    }

    // הכרטיסייה זקוקה לכל קישורי הספר (ניווט חופשי + בחירת כלל המפרשים),
    // בעוד מסך ה-PDF ממלא את tab.links בחלון סביב המיקום בלבד —
    // לכן משדרגים לרשימה המלאה גם כשהחלון כבר מולא.
    if (!tab.linksAreComplete) {
      try {
        final library = await DataRepository.instance.library;
        final textBook =
            library.getCompanionBook(tab.book, TextBook) as TextBook?;
        if (textBook != null) {
          final loaded = await textBook.links
            ..sort((a, b) => a.index1.compareTo(b.index1));
          if (!mounted) return;
          tab.setLinksForSource(loaded, sourceBook: textBook);
          tab.linksAreComplete = true;
        }
      } catch (e) {
        debugPrint('שגיאה בטעינת links לכרטיסיית מפרשים: $e');
      }
      if (!mounted) return;
      tab.linksLoadingNotifier.value = false;
      _loadCommentatorGroups();
      setState(() {});
    }

    final headings = _sortedHeadings;
    if (identical(tab, widget.tab.sourceTab) &&
        headings != null &&
        _resolveTitleSelection(headings, tab.currentTitle.value).firstIdx < 0 &&
        tab.pageNumber > 1) {
      await _resolveHeadingForPage(tab.pageNumber);
    }
  }

  /// ממקם את הכותרת הנבחרת לפי עמוד PDF נתון (פתיחה מסימניה/שחזור): ממיר את
  /// שורת כל כותרת לעמוד ומבצע חיפוש בינארי לכותרת בעלת העמוד הגבוה ביותר
  /// שאינו עולה על עמוד היעד (הכותרות ממוינות לפי שורה → העמודים מונוטוניים).
  Future<void> _resolveHeadingForPage(int targetPage) async {
    final source = widget.tab.sourceTab;
    final version = _headingSelectionVersion;
    final headings = _sortedHeadings;
    if (headings == null || headings.isEmpty) return;
    try {
      final library = await DataRepository.instance.library;
      final textBook =
          library.getCompanionBook(source.book, TextBook) as TextBook?;
      if (textBook == null) return;

      int lo = 0;
      int hi = headings.length - 1;
      int best = 0;
      while (lo <= hi) {
        final mid = (lo + hi) ~/ 2;
        final page = await textToPdfPage(
          textBook,
          headings[mid].value,
          pdfBook: source.book,
        );
        if (page == null) return; // אין מיפוי אמין — נשארים בברירת המחדל
        if (page <= targetPage) {
          best = mid;
          lo = mid + 1;
        } else {
          hi = mid - 1;
        }
      }
      if (!mounted || version != _headingSelectionVersion) return;
      setState(() {
        _headingIdx = best;
        _selectedParagraphIdx = _kAllPara;
      });
      source.currentTitle.value = headings[best].key;
    } catch (e) {
      debugPrint('שגיאה במיפוי עמוד לכותרת בכרטיסיית מפרשים: $e');
    }
  }

  /// טוען את קבוצות המפרשים (לפי תקופות) מתוך links של ה-sourceTab — זהה
  /// לחישוב שב-[PdfCommentaryPanel], לצורך לשונית "מפרשים".
  void _refreshVisibility() {
    if (!mounted) return;
    setState(() {
      _visibility = null;
      _commentatorGroups = [];
    });
    _loadCommentatorGroups();
  }

  Future<void> _loadCommentatorGroups() async {
    final generation = ++_visibilityLoadGeneration;
    final visibility = await PdfCommentaryVisibility.current();
    if (!mounted || generation != _visibilityLoadGeneration) return;
    final commentatorsSet = <String>{};
    final targetsByTitle = <String, Set<LinkTargetIdentity>>{};
    for (final link in widget.tab.sourceTab.links) {
      if (visibility.allowsLink(link) &&
          LinkTypes.isDependentTextLink(link.connectionType)) {
        final title = utils.getTitleFromPath(link.path2);
        commentatorsSet.add(title);
        if (link.targetBookId case final int bookId) {
          (targetsByTitle[title] ??= {}).add((
            source: link.targetSource,
            bookId: bookId,
          ));
        }
      }
    }
    final available = commentatorsSet.toList();
    await _applyDefaultCommentatorsIfNeeded(available);
    if (!mounted || generation != _visibilityLoadGeneration) return;
    final groups = await groupCommentatorsByEra(
      available,
      sortOrder: context.read<SettingsBloc>().state.bookSortOrder,
      source: widget.tab.sourceTab.book.source,
      targetsByTitle: targetsByTitle,
      sourceByTitle: {
        for (final link in widget.tab.sourceTab.links.where(
          visibility.allowsLink,
        ))
          utils.getTitleFromPath(link.path2): link.targetSource,
      },
    );
    if (!mounted || generation != _visibilityLoadGeneration) return;
    setState(() {
      _visibility = visibility;
      _commentatorGroups = groups;
    });
  }

  Future<void> _applyDefaultCommentatorsIfNeeded(List<String> available) async {
    final tab = widget.tab;
    if (!tab.applyBookSelection || available.isEmpty) return;
    final source = tab.sourceTab;
    final saved = await PdfBookPerBookSettings.load(
      source.book,
      workspaceId: activeWorkspaceIdOf(context),
    );
    final selection =
        saved?.commentatorsTabSelection ??
        (source.activeCommentators.isEmpty
            ? await DefaultCommentators.resolveAutoSelection(
                source.book,
                availableCommentators: available,
                savedSelection: saved?.activeCommentators,
              )
            : null);
    if (!mounted || !identical(tab, widget.tab) || !tab.applyBookSelection) {
      return;
    }
    tab.applyBookSelection = false;
    if (selection == null) return;
    setState(() {
      source.activeCommentators
        ..clear()
        ..addAll(selection);
    });
  }

  @override
  void dispose() {
    _navPeek.dispose();
    _hiddenSelectionSubscription?.cancel();
    _fontSettingsSubscription?.cancel();
    _bookSortOrderSubscription?.cancel();
    _focus.unregisterTabContentFocusRequester(widget.tab);
    widget.tab.sourceTab.currentTitle.removeListener(_syncWithSourceTab);
    _navTabController.removeListener(_handleTabChanged);
    _navTabController.dispose();
    _searchHost.dispose();
    _searchController.dispose();
    _searchFocusNode.dispose();
    _navSearchController.dispose();
    _totalResultsNotifier.dispose();
    _currentIdxNotifier.dispose();
    _searchSnippetsNotifier.dispose();
    _typeSelection.dispose();
    _displayOverride.dispose();
    _allExpandedInChild.dispose();
    super.dispose();
  }

  List<({int lineIdx, String text})> _getParagraphs(
    int headingIdx, {
    int? limit,
  }) {
    final lines = _textLines;
    final headings = _sortedHeadings;
    if (lines == null || headings == null) return const [];
    return headingParagraphs(lines, headings, headingIdx, limit: limit);
  }

  /// טווח שורות לחלונית המפרשים, במספור של `Link.index1` (מאחת). הכותרות
  /// והפסקאות הן אינדקסי שורות מאפס, ולכן מוסיפים להן 1.
  ({int start, int end}) _getLineRangeForPara(
    int headingIdx,
    List<({int lineIdx, String text})> paragraphs,
    int paraIdx,
  ) {
    final headings = _sortedHeadings;
    if (headings == null || headingIdx >= headings.length) {
      final fallback = widget.tab.sourceTab.currentTextLineNumber ?? 0;
      return (
        start: fallback,
        end: widget.tab.sourceTab.currentTextLineNumberEnd ?? fallback + 50,
      );
    }
    final start = headings[headingIdx].value;
    final lastLineIndex = (_textLines?.length ?? 0) - 1;
    final end = headingIdx + 1 < headings.length
        ? headings[headingIdx + 1].value - 1
        : (lastLineIndex >= start ? lastLineIndex : start);
    if (paraIdx != _kAllPara &&
        paragraphs.isNotEmpty &&
        paraIdx < paragraphs.length) {
      final lineIdx = paragraphs[paraIdx].lineIdx;
      final paraEnd = paraIdx + 1 < paragraphs.length
          ? paragraphs[paraIdx + 1].lineIdx - 1
          : end;
      return (start: lineIdx + 1, end: paraEnd + 1);
    }
    return (start: start + 1, end: end + 1);
  }

  /// Ctrl (או Cmd ב-macOS) לחוץ כרגע — לזיהוי ריבוי-בחירה בלחיצת ניווט.
  bool _isCtrlPressed() =>
      HardwareKeyboard.instance.isControlPressed ||
      HardwareKeyboard.instance.isMetaPressed;

  /// מספרי השורות של טווח כותרת/פסקה (מוגבל למניעת קבוצות ענק).
  List<int> _linesForNavItem(int headingIdx, int paraIdx) {
    final paras = _getParagraphs(headingIdx);
    final safe = paraIdx == _kAllPara || paras.isEmpty
        ? _kAllPara
        : paraIdx.clamp(0, paras.length - 1);
    final range = _getLineRangeForPara(headingIdx, paras, safe);
    if (range.end < range.start || range.end - range.start > 3000) {
      return [range.start];
    }
    return [for (int l = range.start; l <= range.end; l++) l];
  }

  /// Ctrl+לחיצה על פריט ניווט: מוסיף/מסיר את שורותיו מריבוי-הבחירה (toggle).
  void _ctrlToggleNavItem(int headingIdx, int paraIdx) {
    final lines = _linesForNavItem(headingIdx, paraIdx);
    if (lines.isEmpty) return;
    setState(() {
      if (lines.every(_extraLines.contains)) {
        _extraLines.removeAll(lines);
      } else {
        // שמירת הטווח הראשי הנוכחי כחלק מהאיחוד לפני הוספת הקטע החדש.
        _extraLines.addAll(
          _linesForNavItem(_selectedHeadingIdx, _selectedParagraphIdx),
        );
        _extraLines.addAll(lines);
      }
    });
  }

  /// האם שורות פריט הניווט נמצאות בריבוי-הבחירה (להדגשה).
  bool _isNavItemInMulti(int headingIdx, int paraIdx) {
    if (_extraLines.isEmpty) return false;
    return _linesForNavItem(headingIdx, paraIdx).any(_extraLines.contains);
  }

  @override
  Widget build(BuildContext context) {
    super.build(context); // נדרש ע"י AutomaticKeepAliveClientMixin
    if (_sortedHeadings == null) _initHeadings();
    final paragraphs = _getParagraphs(_selectedHeadingIdx);
    final safeParaIdx = _selectedParagraphIdx == _kAllPara || paragraphs.isEmpty
        ? _kAllPara
        : _selectedParagraphIdx.clamp(0, paragraphs.length - 1);
    final range = _getLineRangeForPara(
      _selectedHeadingIdx,
      paragraphs,
      safeParaIdx,
    );

    return Focus(
      autofocus: true,
      onKeyEvent: (_, event) => handleCommentatorsTabShortcuts(
        event,
        onZoom: _changeCommentaryFontSize,
        onResetZoom: _changeCommentaryFontSize,
        onPrint: () => _panelKey.currentState?.printDisplayedCommentaries(),
        onSearch: _openSearchPanel,
        onToggleNavPane: _toggleNavPane,
        onPrevMajor: _navigateToPrevHeading,
        onPrevMinor: _navigateToPrevParagraph,
        onNextMinor: _navigateToNextParagraph,
        onNextMajor: _navigateToNextHeading,
        onToggleAllExpanded: () => _panelKey.currentState?.toggleAllExpanded(),
      ),
      child: Scaffold(
        body: AppTopBarLayout(
          children: [
            _buildAppTopBar(context),
            Expanded(
              child: NavSidePanel(
                isOpen: _navPaneOpen,
                peek: _navPeek,
                alignment: AlignmentDirectional.centerEnd,
                paneWidth: _kNavPaneWidth,
                onClose: () => setState(() => _navPaneOpen = false),
                paneContent: NavPanelSearchScope(
                  host: _searchHost,
                  child: _buildSidePane(context),
                ),
                mainContent: LayoutBuilder(
                  builder: (context, constraints) =>
                      ValueListenableBuilder<bool>(
                        valueListenable:
                            widget.tab.sourceTab.linksLoadingNotifier,
                        builder: (context, linksLoading, _) =>
                            _buildCommentaryPanel(
                              context,
                              range: range,
                              linksLoading: linksLoading,
                              availableWidth: constraints.maxWidth,
                            ),
                      ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildCommentaryPanel(
    BuildContext context, {
    required ({int start, int end}) range,
    required bool linksLoading,
    required double availableWidth,
  }) {
    final textMaxWidth = resolveTextColumnMaxWidth(
      setting: context.select((SettingsBloc bloc) => bloc.state.textMaxWidth),
      availableWidth: availableWidth,
    );
    // הרוחב עובר לתוך הרשימה ולא עוטף אותה מבחוץ, כדי שפס הגלילה יישאר
    // צמוד לדופן החלון (כמו בכרטיסיית הטקסט).
    return PdfCommentaryPanel(
      key: _panelKey,
      tab: widget.tab.sourceTab,
      linksCount: widget.tab.sourceTab.links.length,
      linksLoading: linksLoading,
      contentMaxWidth: textMaxWidth > 0 ? textMaxWidth : null,
      isFullScreen: true,
      enableInternalFilter: false,
      onSelectCommentatorsRequested: _openCommentatorsTab,
      lineStartOverride: range.start,
      lineEndOverride: range.end,
      extraLineIndices: _extraLines.isEmpty ? null : _extraLines,
      displayProfile: _profileFor(
        context,
        TextDisplaySlot.commentaryDisplay,
      ),
      copyDisplayProfile: _profileFor(
        context,
        TextDisplaySlot.commentaryDisplay.copyWith(channel: TextChannel.copy),
      ),
      openBookCallback: (tab) =>
          openPreparedTab(context, tab, navigateToPositionIfReused: true),
      fontSize:
          widget.tab.commentatorsFontSize ??
          context.select(
            (SettingsBloc bloc) => bloc.state.commentatorsFontSize,
          ),
      externalSearchController: _searchController,
      externalTotalResultsNotifier: _totalResultsNotifier,
      externalCurrentIndexNotifier: _currentIdxNotifier,
      externalSearchSnippetsNotifier: _searchSnippetsNotifier,
      typeSelection: _typeSelection,
      externalAllExpandedNotifier: _allExpandedInChild,
    );
  }

  void _toggleNavPane() {
    setState(() => _navPaneOpen = !_navPaneOpen);
    if (_navPaneOpen && _navTabController.index == 0) {
      _scrollNavToSelectedHeading();
      _focusNavigationSearch();
    }
  }

  void _focusNavigationSearch() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted ||
          !_navPaneOpen ||
          _navTabController.index != 0 ||
          !TickerMode.valuesOf(context).enabled ||
          isContentCovered(context) ||
          !NavPanelSearch.isWide(context)) {
        return;
      }
      final activePane = context.read<TabsBloc?>()?.state.activePane;
      if (activePane != null && !identical(activePane, widget.tab)) return;
      _searchHost.openCollapsibleSearch(0);
    });
  }

  void _navigateToPrevParagraph() {
    if (!_isNavigationReady) return;
    final paragraphs = _getParagraphs(_selectedHeadingIdx);
    final hasPreviousParagraph =
        _selectedParagraphIdx > 0 && paragraphs.isNotEmpty;
    if (!hasPreviousParagraph &&
        _selectedParagraphIdx != 0 &&
        _selectedHeadingIdx <= 0) {
      return;
    }
    _extraLines.clear();
    if (hasPreviousParagraph) {
      setState(() => _selectedParagraphIdx--);
      return;
    }
    // מפסקה הראשונה → חזרה ל"כל הכותרת"
    if (_selectedParagraphIdx == 0) {
      setState(() => _selectedParagraphIdx = _kAllPara);
      return;
    }
    // מ"כל הכותרת" → הכותרת הקודמת (כולה)
    final prevHeadingIdx = _selectedHeadingIdx - 1;
    setState(() {
      _selectedHeadingIdx = prevHeadingIdx;
      _selectedParagraphIdx = _kAllPara;
      _expandedHeadings.add(prevHeadingIdx);
    });
  }

  void _navigateToNextParagraph() {
    if (!_isNavigationReady) return;
    final paragraphs = _getParagraphs(_selectedHeadingIdx);
    final hasNextParagraph = _selectedParagraphIdx + 1 < paragraphs.length;
    if (!hasNextParagraph &&
        (_sortedHeadings == null ||
            _selectedHeadingIdx + 1 >= _sortedHeadings!.length)) {
      return;
    }
    _extraLines.clear();
    // מ"כל הכותרת" (-1) → פסקה ראשונה (0); אחרת לפסקה הבאה
    if (hasNextParagraph) {
      setState(() => _selectedParagraphIdx++);
      return;
    }
    final nextHeadingIdx = _selectedHeadingIdx + 1;
    setState(() {
      _selectedHeadingIdx = nextHeadingIdx;
      _selectedParagraphIdx = _kAllPara;
      _expandedHeadings.add(nextHeadingIdx);
    });
  }

  MapEntry<String, int>? get _selectedHeading {
    final headings = _sortedHeadings;
    final index = _selectedHeadingIdx;
    if (headings == null || index < 0 || index >= headings.length) return null;
    return headings[index];
  }

  /// עמוד ה-PDF של שורת הכותרת, אם נמצא לה מיפוי.
  Future<int?> _pdfPageForHeading(PdfBook book, int line) async {
    try {
      final library = await DataRepository.instance.library;
      final textBook = library.getCompanionBook(book, TextBook) as TextBook?;
      if (textBook == null) return null;
      return await textToPdfPage(textBook, line, pdfBook: book);
    } catch (e) {
      debugPrint('שגיאה במיפוי כותרת לעמוד בכרטיסיית מפרשים: $e');
      return null;
    }
  }

  Future<void> _addBookmark(BuildContext context) async {
    final source = widget.tab.sourceTab;
    final bookmarkBloc = context.read<BookmarkBloc>();
    final workspaceId = activeWorkspaceIdOf(context);
    final book = source.book;
    final selected = _selectedHeading;
    final heading = (selected?.key ?? source.currentTitle.value).trim();
    final commentators = source.activeCommentators.toList();
    int page = source.pdfViewerController.isReady
        ? (source.pdfViewerController.pageNumber ?? source.pageNumber)
        : source.pageNumber;
    if (selected != null) {
      page = await _pdfPageForHeading(book, selected.value) ?? page;
    }
    final ref = addBookTitleToRef(
      heading.isEmpty ? 'עמוד $page' : heading,
      book.title,
    );
    final added = bookmarkBloc.addPdfCommentatorsBookmark(
      ref: 'מפרשים | $ref',
      book: book,
      index: page,
      commentatorsToShow: commentators,
      pdfCommentatorsHeading: heading.isEmpty ? null : heading,
      workspaceId: workspaceId,
    );
    UiSnack.show(
      added ? NotesMessages.bookmarkAdded : NotesMessages.bookmarkAlreadyExists,
    );
  }

  Widget _buildAppTopBar(BuildContext context) {
    final isCompact = AppDensity.of(context).isCompact;
    final source = widget.tab.sourceTab;
    final heading = (_selectedHeading?.key ?? source.currentTitle.value).trim();
    final ref = addBookTitleToRef(
      heading.isEmpty ? 'עמוד ${source.pageNumber}' : heading,
      source.book.title,
    );
    return CommentatorsTabTopBar(
      title: 'מפרשים על $ref',
      titleMaxLines: 1,
      prevMajorTooltip: 'הכותרת הקודמת',
      nextMajorTooltip: 'הכותרת הבאה',
      navPaneOpen: _navPaneOpen,
      navPeek: _navPeek,
      onToggleNavPane: _toggleNavPane,
      onPrevMajor: _navigateToPrevHeading,
      onPrevMinor: _navigateToPrevParagraph,
      onNextMinor: _navigateToNextParagraph,
      onNextMajor: _navigateToNextHeading,
      // תצוגת הטקסט של המפרשים: לחיצה מחליפה ניקוד, החץ פותח את הפרופיל
      textDisplayAction: ActionButtonData(
        widget: TextDisplayBarButton(
          removeNikud: _commentaryProfile.removeNikud,
          compact: isCompact,
          onToggleNikud: _toggleRemoveNikud,
          panelBuilder: _buildDisplayPanel,
        ),
        icon: textDisplayBarIcon(_commentaryProfile.removeNikud),
        tooltip: textDisplayBarTooltip(_commentaryProfile.removeNikud),
        actionId: ToolbarActionId.textDisplay,
        toolbarWidth: BarSplitButton.toolbarWidth(isCompact),
        onPressed: _toggleRemoveNikud,
      ),
      onPrint: () => _panelKey.currentState?.printDisplayedCommentaries(),
      onZoom: _changeCommentaryFontSize,
      onSearch: _openSearchPanel,
      allExpanded: _allExpandedInChild,
      onToggleAllExpanded: () => _panelKey.currentState?.toggleAllExpanded(),
      onAddBookmark: () => _addBookmark(context),
      book: widget.tab.sourceTab.book,
    );
  }

  /// פאנל הצד — סרגל 3 לשוניות זהה לכרטיסיית הטקסט (ניווט / מפרשים / חיפוש).
  Widget _buildSidePane(BuildContext context) {
    return CommentatorsSidePane(
      controller: _navTabController,
      navigation: _buildNavPanel(),
      selection: _buildCommentatorsSelectionTab(),
      search: _buildSearchPanel(),
    );
  }

  /// לשונית "מפרשים" — בחירת המפרשים להצגה (זהה לכרטיסיית הטקסט).
  Widget _buildCommentatorsSelectionTab() {
    final visibility = _visibility;
    if (_commentatorGroups.isEmpty || visibility == null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Text(
            'טוען מפרשים...',
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ),
      );
    }
    // מכל הקישורים הטעונים ולא מהקטע הנבחר: צ׳יפ שנגזר מהקטע נעלם בניווט
    // לקטע שאין בו אותו סוג. זהות הרשימה יציבה, ולכן ה-Expando של המימוש פוגע.
    final allLinks = _visibleLinksCache.forSource(
      widget.tab.sourceTab.links,
      visibility,
    );
    final availableTitles = allLinks
        .where((link) => LinkTypes.isDependentTextLink(link.connectionType))
        .map((link) => utils.getTitleFromPath(link.path2))
        .toSet();
    final chipKeys = widget.tab.sourceTab.activeCommentators.isEmpty
        ? CommentaryTypeFilter.chipKeys(allLinks)
        : CommentaryTypeFilter.chipKeysForCommentators(
            links: allLinks,
            selectedCommentators: widget.tab.sourceTab.activeCommentators
                .where(availableTitles.contains)
                .toList(growable: false),
          );
    return ValueListenableBuilder<Set<String>>(
      valueListenable: _typeSelection,
      builder: (context, selectedTypes, _) {
        final effectiveTypes = CommentaryTypeFilter.effectiveTypes(
          selectedTypes: selectedTypes,
          availableKeys: chipKeys,
        );
        final tab = widget.tab;
        final source = tab.sourceTab;
        final openingSelection = source.activeCommentators.toList();
        return CommentatorsSelectionPanel(
          sortOrder: context.select(
            (SettingsBloc bloc) => bloc.state.bookSortOrder,
          ),
          onSortOrderChanged: (order) =>
              context.read<SettingsBloc>().add(UpdateBookSortOrder(order)),
          groups: _commentatorGroups,
          selectedCommentators: openingSelection
              .where(availableTitles.contains)
              .toList(),
          bookTitle: widget.tab.sourceTab.book.title,
          typeChipKeys: CommentaryTypeFilter.visibleChipKeys(
            chipKeys: chipKeys,
            effectiveTypes: effectiveTypes,
          ),
          selectedTypeChips: effectiveTypes,
          typeChipLabelBuilder: LinkTypes.hebrewLabel,
          commentatorsByType: CommentaryTypeFilter.commentatorsByType(allLinks),
          onTypeChipsChanged: (types) => _typeSelection.value = types,
          onSelectionChanged: (list) async {
            tab.applyBookSelection = false;
            setState(() {
              source.activeCommentators
                ..clear()
                ..addAll(list);
            });
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (mounted) setState(() {});
            });
            // שמירה פר-ספר תמיד (לא תלוי ב-enablePerBookSettings) כדי שהבחירה
            // תיטען בכל פתיחה.
            final settings = PdfBookPerBookSettings(
              commentatorsTabSelection: List.of(list),
            );
            await settings.save(
              source.book,
              workspaceId: activeWorkspaceIdOf(context),
            );
          },
          heCategories: bookCategoriesSource(source.book),
          onCategoryDefaultsSaved: () =>
              PdfBookPerBookSettings.clearCommentatorsTabSelection(
                source.book,
                openingSelection,
                workspaceId: activeWorkspaceIdOf(context),
              ),
        );
      },
    );
  }

  Widget _buildNavPanel() {
    final headings = _sortedHeadings;
    if (headings == null || headings.isEmpty) {
      return const OtzariaEmptyState(
        isCompact: true,
        icon: OtzariaIcons.text_bullet_list_tree_24_regular,
        title: 'אין ניווט',
      );
    }

    return ValueListenableBuilder<TextEditingValue>(
      valueListenable: _navSearchController,
      builder: (context, val, _) {
        final filteredIdx = _navFilteredIndices(val.text);

        final delegate = NavPanelSearchDelegate(
          controller: _navSearchController,
          hintText: NavPanelSearchDelegate.headingsHint,
          icon: OtzariaIcons.search_in_titles_24_regular,
          onClear: () {},
        );

        return NavPanelCollapsibleSearch(
          presentation: NavPanelSearchPresentation.persistent,
          delegate: delegate,
          child: NavTreeFocusGroup(
            child: ScrollablePositionedList.builder(
              itemScrollController: _navScrollController,
              // +1 עבור הכותרת הראשית, שנגללת עם הרשימה (פריט 0).
              itemCount: filteredIdx.length + 1,
              padding: kNavTreeListPadding,
              itemBuilder: (context, listIdx) {
                if (listIdx == 0) {
                  return NavTreeHeader(
                    title: widget.tab.sourceTab.book.title,
                    trailing: const NavPanelSearchToggle(),
                  );
                }
                final idx = filteredIdx[listIdx - 1];
                final isGroupStart = listIdx == 1;
                final isGroupEnd = listIdx == filteredIdx.length;
                final isActiveHeading = idx == _selectedHeadingIdx;
                final isExpanded = _expandedHeadings.contains(idx);
                // מכווצת — די בפסקה אחת כדי לדעת אם להציג חץ.
                final paras = _getParagraphs(
                  idx,
                  limit: isExpanded ? null : 1,
                );

                final headingRow = _buildHeadingRow(
                  context: context,
                  headingText: headings[idx].key,
                  // מודגש כשנבחרה "כל הכותרת", או כשהיא בריבוי-הבחירה.
                  isSelected:
                      (isActiveHeading && _selectedParagraphIdx == _kAllPara) ||
                      _isNavItemInMulti(idx, _kAllPara),
                  isExpanded: isExpanded,
                  hasChildren: paras.isNotEmpty,
                  // לחיצה על גוף הכותרת = בחירת כל הכותרת (כל המפרשים) + הרחבה
                  onTap: () {
                    if (_isCtrlPressed()) {
                      _ctrlToggleNavItem(idx, _kAllPara);
                      return;
                    }
                    setState(() {
                      _selectedHeadingIdx = idx;
                      _selectedParagraphIdx = _kAllPara;
                      if (paras.isNotEmpty) _expandedHeadings.add(idx);
                      _extraLines.clear();
                    });
                  },
                  // לחיצה על החץ = הרחבה/כיווץ בלבד, בלי לשנות את הבחירה
                  onToggleExpand: paras.isNotEmpty
                      ? () {
                          setState(() {
                            if (isExpanded) {
                              _expandedHeadings.remove(idx);
                            } else {
                              _expandedHeadings.add(idx);
                            }
                          });
                        }
                      : null,
                );

                if (paras.isEmpty || !isExpanded) {
                  return NavTreeGroupCard(
                    isGroupStart: isGroupStart,
                    isGroupEnd: isGroupEnd,
                    child: headingRow,
                  );
                }

                return Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    NavTreeGroupCard(
                      isGroupStart: isGroupStart,
                      isGroupEnd: false,
                      child: headingRow,
                    ),
                    ...List.generate(paras.length, (pi) {
                      final words = paras[pi].text
                          .split(RegExp(r'\s+'))
                          .where((w) => w.isNotEmpty)
                          .take(4)
                          .join(' ');
                      final isParaSelected =
                          (isActiveHeading && _selectedParagraphIdx == pi) ||
                          _isNavItemInMulti(idx, pi);
                      return NavTreeGroupCard(
                        isGroupStart: false,
                        isGroupEnd: isGroupEnd && pi == paras.length - 1,
                        child: _buildParagraphRow(
                          context: context,
                          text: words,
                          isSelected: isParaSelected,
                          onTap: () {
                            if (_isCtrlPressed()) {
                              _ctrlToggleNavItem(idx, pi);
                              return;
                            }
                            setState(() {
                              _selectedHeadingIdx = idx;
                              _selectedParagraphIdx = pi;
                              _extraLines.clear();
                            });
                          },
                        ),
                      );
                    }),
                  ],
                );
              },
            ),
          ),
        );
      },
    );
  }

  Widget _buildHeadingRow({
    required BuildContext context,
    required String headingText,
    required bool isSelected,
    required bool isExpanded,
    required bool hasChildren,
    required VoidCallback onTap,
    VoidCallback? onToggleExpand,
  }) {
    return NavTreeTile.category(
      title: headingText,
      level: 0,
      isSelected: isSelected,
      isExpanded: isExpanded,
      hasChildren: hasChildren,
      onTap: onTap,
      onToggleExpand: onToggleExpand,
    );
  }

  Widget _buildParagraphRow({
    required BuildContext context,
    required String text,
    required bool isSelected,
    required VoidCallback onTap,
  }) {
    return NavTreeTile.book(
      title: text,
      level: 1,
      isSelected: isSelected,
      icon: OtzariaIcons.text_bullet_list_24_regular,
      onTap: onTap,
    );
  }

  Widget _buildSearchPanel() {
    return CommentarySearchPane(
      controller: _searchController,
      focusNode: _searchFocusNode,
      hintText: 'חיפוש במפרשים...',
      totalResults: _totalResultsNotifier,
      currentResult: _currentIdxNotifier,
      snippets: _searchSnippetsNotifier,
      onPrevious: () => _panelKey.currentState?.navigateSearchPrev(),
      onNext: () => _panelKey.currentState?.navigateSearchNext(),
      onSnippetTap: (globalIndex) =>
          _panelKey.currentState?.navigateToGlobalIndex(globalIndex),
    );
  }
}
