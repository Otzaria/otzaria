import 'package:otzaria/theme/app_density.dart';
import 'package:otzaria/theme/app_tokens.dart';
import 'package:flutter/material.dart';
import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:otzaria/tools/gematria/widgets/gematria_status_bar.dart';
import 'package:otzaria/widgets/feedback/loading_indicator.dart';
import 'package:otzaria_icons/otzaria_icons.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/core/messages/common_messages.dart';
import 'package:otzaria/core/messages/tools_messages.dart';
import 'package:otzaria/data/constants/database_constants.dart';
import 'package:otzaria/core/ui_snack.dart';
import 'package:otzaria/settings/settings_exports.dart';
import 'package:otzaria/tools/gematria/gematria_search.dart';
import 'package:otzaria/tools/gematria/models/gematria_search_result.dart';
import 'package:otzaria/tools/gematria/widgets/gematria_result_card.dart';
import 'package:otzaria/tools/tool_query.dart';
import 'package:otzaria/widgets/layout/context_overlay_panel.dart';
import 'package:otzaria/widgets/layout/tool_scaffold.dart';
import 'package:otzaria/utils/text/text_manipulation.dart' as utils;
import 'package:otzaria/widgets/navigation/app_top_bar.dart';
import 'package:otzaria/widgets/text/otzaria_search_field.dart';
import 'package:otzaria/shortcuts/current_window_search_activator.dart';
import 'package:otzaria/widgets/widgets_exports.dart';

String _bookNameWithoutTextExtension(String fileName) {
  final lower = fileName.toLowerCase();
  for (final extension in ['.txt', '.text']) {
    if (lower.endsWith(extension)) {
      return fileName.substring(0, fileName.length - extension.length).trim();
    }
  }
  return fileName.trim();
}

class GematriaSearchScreen extends StatefulWidget {
  const GematriaSearchScreen({super.key, this.queryInbox});

  final ToolQueryInbox? queryInbox;

  @override
  GematriaSearchScreenState createState() => GematriaSearchScreenState();
}

class GematriaSearchScreenState extends State<GematriaSearchScreen>
    with ToolQueryConsumer {
  final TextEditingController _searchController = TextEditingController();
  final FocusNode _searchFocusNode = FocusNode();
  List<GematriaSearchResult> _searchResults = [];
  bool _isSearching = false;
  int? _lastGematriaValue; // ערך הגימטריה האחרון שחיפשנו
  bool _hasMoreResults = false; // האם יש יותר תוצאות מהמקסימום
  bool _hasSearched = false; // האם בוצע חיפוש בפועל
  bool _libraryMissing = false; // אין במה לחפש: לא "לא נמצאו תוצאות"
  bool _showingSettings = false;
  List<String> _activeParams = []; // פרמטרי החיפוש האחרון, לתצוגה למשתמש
  int _latestSearchId = 0;

  @override
  ToolQueryInbox? get toolQueryInbox => widget.queryInbox;

  @override
  void applyToolQuery(ToolQuery query) {
    fillSearchField(_searchController, linkQueryText(query.text));
    // פאנל ההגדרות מסתיר את התוצאות.
    if (_showingSettings) setState(() => _showingSettings = false);
    _performSearch();
  }

  /// בונה את תוויות פרמטרי הגימטריה הפעילים להצגה למשתמש (שיטה + דגלים).
  @visibleForTesting
  static List<String> buildActiveParamLabels({
    required String gematriaMethod,
    required bool useWithKolel,
    required bool wholeVerseOnly,
    required bool torahOnly,
    required bool filterDuplicates,
  }) {
    final labels = <String>[
      switch (gematriaMethod) {
        'small' => 'גימטריה קטנה',
        'finalLetters' => 'אותיות סופיות',
        _ => 'גימטריה רגילה',
      },
    ];
    if (useWithKolel) labels.add('עם הכולל');
    if (wholeVerseOnly) labels.add('פסוק שלם');
    if (torahOnly) labels.add('תורה בלבד');
    if (filterDuplicates) labels.add('ללא כפילויות');
    return labels;
  }

  /// טקסט מקישור מגיע לרוב מנוקד או עם גרשיים, שהשדה דוחה כקלט לא תקין.
  @visibleForTesting
  static String linkQueryText(String text) =>
      utils.removeVolwels(text).replaceAll(RegExp(r'''["'׳״]'''), '').trim();

  static String _gematriaMethodSetting() {
    if (Settings.getValue<bool>('key-gematria-use-small') ?? false) {
      return 'small';
    }
    if (Settings.getValue<bool>('key-gematria-use-final-letters') ?? false) {
      return 'finalLetters';
    }
    return 'regular';
  }

  static bool _useWithKolelSetting() =>
      Settings.getValue<bool>('key-gematria-use-with-kolel') ?? false;

  /// הערך שהחיפוש מחפש עבור [text]: מספר כמו שהוא, או הגימטריה של הטקסט
  /// לפי [method], ועם [withKolel] בתוספת מספר המילים. null = קלט לא תקין.
  @visibleForTesting
  static int? targetValue(
    String text, {
    required String method,
    required bool withKolel,
  }) {
    final numericValue = int.tryParse(text);
    if (numericValue != null) return numericValue;
    // אותיות עבריות, סופיות, רווחים ומספרים
    if (!RegExp(r'^[א-תםןךףץ\s0-9]+$').hasMatch(text)) return null;
    final value = GimatriaSearch.gimatria(text, method: method);
    if (!withKolel) return value;
    return value + text.trim().split(RegExp(r'\s+')).length;
  }

  /// מחזירה אם תוצאת החיפוש שייכת לבקשה העדכנית ביותר.
  @visibleForTesting
  static bool isLatestSearch(int searchId, int latestSearchId) =>
      searchId == latestSearchId;

  // סדר ספרי התנ"ך
  static const List<String> _tanachOrder = [
    // תורה
    'בראשית', 'שמות', 'ויקרא', 'במדבר', 'דברים',
    // נביאים ראשונים
    'יהושע', 'שופטים', 'שמואל א', 'שמואל ב', 'מלכים א', 'מלכים ב',
    // נביאים אחרונים
    'ישעיהו', 'ירמיהו', 'יחזקאל',
    'הושע', 'יואל', 'עמוס', 'עובדיה', 'יונה', 'מיכה', 'נחום', 'חבקוק', 'צפניה',
    'חגי', 'זכריה', 'מלאכי',
    // כתובים
    'תהילים', 'משלי', 'איוב',
    'שיר השירים', 'רות', 'איכה', 'קהלת', 'אסתר',
    'דניאל', 'עזרא', 'נחמיה', 'דברי הימים א', 'דברי הימים ב',
  ];

  int _getBookOrder(String fileName) {
    // חילוץ שם הספר מהנתיב
    final bookName = _bookNameWithoutTextExtension(fileName);
    final index = _tanachOrder.indexOf(bookName);
    return index >= 0 ? index : 999; // ספרים לא מוכרים בסוף
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => _searchFocusNode.requestFocus(),
    );
  }

  @override
  void deactivate() {
    if (_showingSettings) {
      _showingSettings = false;
    }
    super.deactivate();
  }

  @override
  void dispose() {
    _searchController.dispose();
    _searchFocusNode.dispose();
    super.dispose();
  }

  void _toggleSettings() {
    final wasVisible = _showingSettings;
    setState(() => _showingSettings = !_showingSettings);
    if (wasVisible) {
      _rerunSearchIfNeeded();
    }
  }

  void _rerunSearchIfNeeded() {
    if (_searchController.text.trim().isNotEmpty && _hasSearched) {
      _performSearch();
    }
  }

  void _clearResults() {
    _latestSearchId++;
    setState(() {
      _searchResults = [];
      _lastGematriaValue = null;
      _hasMoreResults = false;
      _hasSearched = false;
      _isSearching = false;
      _activeParams = [];
    });
  }

  Future<void> _performSearch() async {
    final searchText = _searchController.text.trim();
    // כל ניסיון חדש מבטל תוצאה אסינכרונית קודמת — גם אם הקלט החדש ריק,
    // לא תקין או שערכו אפס ואיננו מגיע לשלב הרצת החיפוש.
    final searchId = ++_latestSearchId;

    if (searchText.isEmpty) {
      _clearResults();
      return;
    }

    // טעינת ההגדרות הבוקריות ישירות מה-Settings
    final gematriaMethod = _gematriaMethodSetting();
    final useWithKolel = _useWithKolelSetting();
    final maxResults =
        Settings.getValue<int>('key-gematria-max-results') ?? 100;
    final filterDuplicates =
        Settings.getValue<bool>('key-gematria-filter-duplicates') ?? false;
    final wholeVerseOnly =
        Settings.getValue<bool>('key-gematria-whole-verse-only') ?? false;
    final torahOnly =
        Settings.getValue<bool>('key-gematria-torah-only') ?? false;

    final targetGimatria = targetValue(
      searchText,
      method: gematriaMethod,
      withKolel: useWithKolel,
    );
    if (targetGimatria == null) {
      if (mounted) {
        _clearResults();
        UiSnack.showError(ToolsMessages.gematriaInvalidInput);
      }
      return;
    }

    if (targetGimatria == 0) {
      _clearResults();
      return;
    }

    final activeParams = buildActiveParamLabels(
      gematriaMethod: gematriaMethod,
      useWithKolel: useWithKolel,
      wholeVerseOnly: wholeVerseOnly,
      torahOnly: torahOnly,
      filterDuplicates: filterDuplicates,
    );

    setState(() {
      _isSearching = true;
      _searchResults = [];
      _lastGematriaValue = targetGimatria;
      _hasSearched = true;
      _libraryMissing = false;
      _activeParams = activeParams;
    });

    try {
      // קבלת נתיב הספרייה מההגדרות
      final libraryPath =
          Settings.getValue<String>(SettingsRepository.keyLibraryPath) ?? '.';

      // Define book titles to search based on settings
      List<String>? bookTitlesToSearch;
      if (torahOnly) {
        bookTitlesToSearch = _tanachOrder.take(5).toList(); // Torah only
      } else {
        bookTitlesToSearch = _tanachOrder; // All Tanach
      }

      // חיפוש בתיקיות ספציפיות בלבד (for fallback file search)
      final searchPaths = torahOnly
          ? ['$libraryPath/ספרייה/תנך/תורה']
          : [
              '$libraryPath/ספרייה/תנך/תורה',
              '$libraryPath/ספרייה/תנך/נביאים',
              '$libraryPath/ספרייה/תנך/כתובים',
            ];

      // searchInFiles בוחר בין DB ממוקד לבין fallback על התיקיות;
      // אין לסרוק את כל הספרייה כשחיפוש תקין החזיר אפס תוצאות.
      final allResults = await GimatriaSearch.searchInFiles(
        searchPaths,
        targetGimatria,
        maxPhraseWords: 8,
        fileLimit: maxResults + 1, // מבקשים אחד יותר כדי לדעת אם יש עוד
        wholeVerseOnly: wholeVerseOnly,
        gematriaMethod: gematriaMethod,
        useWithKolel: useWithKolel,
        bookTitles: bookTitlesToSearch,
      );

      if (!mounted || !isLatestSearch(searchId, _latestSearchId)) return;

      // בדיקה אם יש יותר תוצאות מהמקסימום
      final hasMoreResults = allResults.length > maxResults;
      var finalResults = allResults.take(maxResults).toList();

      // סינון כפילויות אם נדרש
      if (filterDuplicates) {
        final seen = <String>{};
        finalResults = finalResults.where((result) {
          // הסרת ניקוד וטעמים לפני השוואה
          final key = utils.removeVolwels(result.text);
          if (seen.contains(key)) {
            return false;
          }
          seen.add(key);
          return true;
        }).toList();
      }

      // המרת התוצאות לפורמט של המסך
      setState(() {
        _hasMoreResults = hasMoreResults;
        _searchResults = finalResults.map((result) {
          // חילוץ שם הקובץ
          final relativePath = result.file
              .replaceFirst(libraryPath, '')
              .replaceAll('\\', '/');
          final fileName = _bookNameWithoutTextExtension(
            relativePath.split('/').last,
          );

          // בניית הנתיב עם מספר הפסוק
          String displayPath = result.path.isNotEmpty ? result.path : fileName;

          if (result.verseNumber.isNotEmpty) {
            displayPath = '$displayPath, פסוק ${result.verseNumber}';
          } else if (result.path.isEmpty) {
            displayPath = '$displayPath, שורה ${result.line}';
          }

          return GematriaSearchResult(
            bookTitle: fileName,
            internalPath: displayPath,
            preview: result.text,
            data: result,
          );
        }).toList();

        // מיון התוצאות לפי סדר התנ"ך
        _searchResults.sort((a, b) {
          final aOrder = _getBookOrder(a.bookTitle);
          final bOrder = _getBookOrder(b.bookTitle);
          if (aOrder != bOrder) {
            return aOrder.compareTo(bOrder);
          }
          // אם אותו ספר, מיין לפי מספר השורה
          final aResult = a.data;
          final bResult = b.data;
          return aResult.line.compareTo(bResult.line);
        });

        _isSearching = false;
      });
    } catch (e) {
      if (!mounted || !isLatestSearch(searchId, _latestSearchId)) return;
      setState(() {
        _isSearching = false;
        _searchResults = [];
        _libraryMissing = e is LibraryMissingError;
      });
      if (e is LibraryMissingError) return;
      UiSnack.showError(ToolsMessages.gematriaSearchError(e));
    }
  }

  @override
  Widget build(BuildContext context) {
    return ToolScaffold(
      onSearchShortcut: _searchFocusNode.requestFocus,
      searchShortcut: currentWindowSearchActivator(context),
      // חלונית ההגדרות מכסה את כל רוחב הגוף; רק התוצאות ממורכזות.
      centerContent: false,
      topBar: AppTopBar(
        center: AppTopBarField(
          // ערך הגימטריה מוצג כבר בזמן ההקלדה (#7013); רק השדה נבנה מחדש,
          // לא התוצאות ושאר המסך.
          child: ListenableBuilder(
            listenable: _searchController,
            builder: (context, _) => OtzariaSearchField(
              controller: _searchController,
              focusNode: _searchFocusNode,
              hintText: 'חפש גימטריה...',
              autofocus: true,
              onSubmitted: (_) => _performSearch(),
              onClear: _clearResults,
              trailingActions: _liveValueActions(context),
              icon: OtzariaIcons.search_in_numbered_list_24_regular,
              onIconPressed: _performSearch,
              iconTooltip: 'חפש',
            ),
          ),
        ),
        trailingItems: [
          AppTopBarItem(
            widget: BarButton.icon(
              compact: AppDensity.of(context).isCompact,
              tooltip: 'הגדרות גימטריה',
              icon: FluentIcons.settings_24_regular,
              selected: _showingSettings,
              onPressed: _toggleSettings,
            ),
          ),
        ],
      ),
      body: Stack(
        children: [
          Positioned.fill(child: _buildResultsContent()),
          Positioned.fill(child: _buildSettingsOverlay()),
        ],
      ),
    );
  }

  /// ערך הגימטריה של הטקסט שבשדה, כפי שהחיפוש יחשב אותו. לא מוצג לשדה ריק,
  /// למספר (הערך הוא המספר עצמו), לקלט לא תקין או לערך אפס.
  List<Widget>? _liveValueActions(BuildContext context) {
    final text = _searchController.text.trim();
    if (text.isEmpty || int.tryParse(text) != null) return null;
    final value = targetValue(
      text,
      method: _gematriaMethodSetting(),
      withKolel: _useWithKolelSetting(),
    );
    if (value == null || value == 0) return null;
    return [
      Tooltip(
        message: 'ערך גימטריה',
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: AppTokens.spaceSM),
          child: Text(
            '$value',
            key: const ValueKey('gematria-live-value'),
            style: TextStyle(
              fontWeight: FontWeight.w600,
              color: Theme.of(context).colorScheme.primary,
            ),
          ),
        ),
      ),
    ];
  }

  Widget _buildStatusBar() {
    return GematriaStatusBar(
      value: _lastGematriaValue!,
      resultsText: _hasMoreResults
          ? 'הוגבל ל-${_searchResults.length} תוצאות'
          : 'נמצאו ${_searchResults.length} תוצאות',
      params: _activeParams,
    );
  }

  Widget _buildResultsContent() {
    return ToolPanelWrapper(
      child: Column(
        children: [
          if (_lastGematriaValue != null) _buildStatusBar(),
          Expanded(child: _buildResultsList()),
        ],
      ),
    );
  }

  Widget _buildSettingsOverlay() {
    return ContextOverlayPanel(
      isOpen: _showingSettings,
      onClose: _toggleSettings,
      title: 'הגדרות',
      child: const Expanded(
        child: SingleChildScrollView(
          child: GematriaSettingsTab(),
        ),
      ),
    );
  }

  Widget _buildResultsList() {
    if (_isSearching) {
      return const LoadingIndicator();
    }

    if (_searchResults.isEmpty && _hasSearched) {
      return OtzariaEmptyState(
        icon: OtzariaIcons.search_in_numbered_list_24_regular,
        title: _libraryMissing
            ? CommonMessages.libraryMissing
            : 'לא נמצאו תוצאות',
      );
    }

    if (_searchResults.isEmpty) {
      return const OtzariaEmptyState(
        icon: FluentIcons.calculator_24_regular,
        title: 'הזן ערך לחיפוש גימטריה',
      );
    }

    return ListView.builder(
      padding: const EdgeInsets.all(AppTokens.spaceMD),
      itemCount: _searchResults.length,
      itemBuilder: (context, index) {
        return GematriaResultCard(
          number: index + 1,
          result: _searchResults[index],
        );
      },
    );
  }
}
