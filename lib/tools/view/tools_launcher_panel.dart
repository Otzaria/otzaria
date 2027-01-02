import 'dart:async';
import 'dart:developer' as developer;
import 'dart:math' as math;

import 'package:collection/collection.dart';
import 'package:otzaria/core/external_link_launcher.dart';
import 'package:otzaria/utils/file/file_picker_dialog_options.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RendererBinding, RenderSliverGrid;
import 'package:flutter/semantics.dart' show SemanticsService;
import 'package:flutter/services.dart';
import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:otzaria_icons/otzaria_icons.dart';
import 'package:otzaria/plugins/bloc/plugin_system_bloc.dart';
import 'package:otzaria/plugins/bloc/plugin_system_event.dart';
import 'package:otzaria/plugins/bloc/plugin_system_state.dart';
import 'package:otzaria/plugins/bloc/plugin_updates_cubit.dart';
import 'package:otzaria/plugins/models/plugin_group.dart';
import 'package:otzaria/plugins/models/plugin_store_trust.dart';
import 'package:otzaria/plugins/services/plugin_update_check_service.dart';
import 'package:otzaria/plugins/view/plugin_actions.dart';
import 'package:otzaria/plugins/view/plugin_settings_screen.dart';
import 'package:otzaria/plugins/view/plugin_group_dialog.dart';
import 'package:otzaria/plugins/utils/plugin_dev_tools_mode.dart';
import 'package:otzaria/plugins/view/widgets/plugin_drop_zone.dart';
import 'package:otzaria/plugins/view/widgets/plugin_trust_dot.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_event.dart';
import 'package:otzaria/settings/engine/settings_state.dart';
import 'package:otzaria/settings/l10n/settings_l10n_exports.dart';
import 'package:otzaria/settings/services/safer_mode_guard.dart';
import 'package:otzaria/tabs/bloc/tabs_bloc.dart';
import 'package:otzaria/tabs/bloc/tabs_state.dart';
import 'package:otzaria/tabs/models/combined_tab.dart';
import 'package:otzaria/tabs/models/tool_tab.dart';
import 'package:otzaria/theme/theme_exports.dart';
import 'package:otzaria/tools/built_in_tools_catalog.dart';
import 'package:otzaria/tools/plugin_group_entries.dart';
import 'package:otzaria/tools/tool_catalog_entry.dart';
import 'package:otzaria/tools/tool_sort_mode.dart';
import 'package:otzaria/tools/view/tool_tile_metrics.dart';
import 'package:otzaria/utils/text/text_manipulation.dart'
    show removeSearchInvisibles;
import 'package:otzaria/widgets/controls/action_buttons.dart';
import 'package:otzaria/widgets/dialogs/dialogs_exports.dart';
import 'package:otzaria/widgets/controls/app_icon_button.dart';
import 'package:otzaria/widgets/feedback/app_info_banner.dart';
import 'package:otzaria/widgets/feedback/edge_scrollbar_behavior.dart';
import 'package:otzaria/widgets/feedback/otzaria_empty_state.dart';
import 'package:otzaria/widgets/layout/app_card.dart';
import 'package:otzaria/widgets/layout/meta_chip.dart';
import 'package:otzaria/widgets/layout/scroll_edge_shadow.dart';
import 'package:otzaria/widgets/misc/app_popup_menu.dart';
import 'package:otzaria/widgets/text/otzaria_search_field.dart';
import 'package:url_launcher/url_launcher.dart';

const String kBuiltInToolsGroupLabel = 'כלים';
const String kPluginsGroupLabel = 'תוספים';
const String kApprovedPluginsGroupLabel = 'תוספים מאושרים';
const String kUnapprovedPluginsGroupLabel = 'תוספים שלא אושרו';

final RegExp _toolSearchNiqqudRe = RegExp(r'[֑-ׇ]');
// לא מחרוזת גולמית משולשת-מרכאות: סורק ה-l10n אינו מזהה אותה ובולע
// את שאר הקובץ, וכל תרגומי הפאנל נחשבים אז "לא בשימוש".
final RegExp _toolSearchPunctuationRe = RegExp('["\'`׳״\\-–—]');
final RegExp _toolSearchWhitespaceRe = RegExp(r'\s+');

/// מנרמל טקסט להשוואת חיפוש: גרשיים, מקפים וניקוד אינם אמורים למנוע התאמה.
@visibleForTesting
String normalizeToolSearchText(String value) {
  return value
      .replaceAll(_toolSearchNiqqudRe, '')
      .replaceAll(_toolSearchPunctuationRe, '')
      .replaceAll(_toolSearchWhitespaceRe, ' ')
      .trim()
      .toLowerCase();
}

/// מסנן רשומות לפי מחרוזת חיפוש, מול התווית ומול שם התוסף.
@visibleForTesting
List<ToolCatalogEntry> filterToolEntries(
  List<ToolCatalogEntry> entries,
  String query,
) => _filterToolEntries(entries, normalizeToolSearchText(query));

List<ToolCatalogEntry> _filterToolEntries(
  List<ToolCatalogEntry> entries,
  String normalized,
) {
  if (normalized.isEmpty) return entries;
  return entries.where((entry) {
    if (normalizeToolSearchText(entry.label).contains(normalized)) return true;
    final pluginName = entry.plugin?.name;
    return pluginName != null &&
        normalizeToolSearchText(pluginName).contains(normalized);
  }).toList();
}

/// פריסת הרשת. `rowExtent` ריק = קוביות ריבועיות; `gutter` הוא הרצועה לפס
/// הגלילה.
typedef _GridLayout = ({
  double gridWidth,
  int columns,
  double? rowExtent,
  double gutter,
});

typedef ToolGroup = ({String label, List<ToolCatalogEntry> entries});

/// מקבץ רשומות עוקבות לפי קבוצת התצוגה בלי לשנות את סדרן.
@visibleForTesting
List<ToolGroup> groupToolEntries(List<ToolCatalogEntry> entries) {
  final groups = <ToolGroup>[];
  for (final entry in entries) {
    final label = switch (entry.launcherGroup) {
      ToolsLauncherGroup.builtInTools => kBuiltInToolsGroupLabel,
      ToolsLauncherGroup.approvedPlugins => kApprovedPluginsGroupLabel,
      ToolsLauncherGroup.unapprovedPlugins => kUnapprovedPluginsGroupLabel,
    };
    if (groups.isNotEmpty && groups.last.label == label) {
      groups.last.entries.add(entry);
    } else {
      groups.add((label: label, entries: [entry]));
    }
  }
  return groups;
}

/// סדר הקוביות כפי שהן מוצגות בפועל: לפי קבוצת התצוגה, ובתוכה כפי שהתקבלו.
@visibleForTesting
List<ToolCatalogEntry> orderedToolEntries(List<ToolCatalogEntry> entries) => [
  for (final group in ToolsLauncherGroup.values)
    ...entries.where((entry) => entry.launcherGroup == group),
];

String _toolLabel(ToolCatalogEntry entry, SettingsLanguage language) =>
    entry is PluginGroupCatalogEntry
    ? entry.label
    : resolveSettingsText(entry.label, language: language);

final _finalHebrewLetter = RegExp(r'[ךםןףץ]');
const _baseHebrewLetters = {'ך': 'כ', 'ם': 'מ', 'ן': 'נ', 'ף': 'פ', 'ץ': 'צ'};

/// במצב א–ב ממיין עותק לתצוגה, אחרי קיפול התיקיות או בחירת תיקייה פתוחה.
/// הסדר האישי וחברי התיקיות נשארים כפי שהתקבלו מהקטלוג.
@visibleForTesting
List<ToolCatalogEntry> sortToolEntriesForDisplay(
  List<ToolCatalogEntry> entries,
  ToolSortMode mode, {
  SettingsLanguage language = SettingsLanguage.source,
}) {
  if (mode == ToolSortMode.personal || entries.length < 2) return entries;
  final normalizedLabels = {
    for (final entry in entries)
      entry:
          normalizeToolSearchText(
            removeSearchInvisibles(_toolLabel(entry, language)),
          ).replaceAllMapped(
            _finalHebrewLetter,
            (match) => _baseHebrewLetters[match[0]]!,
          ),
  };
  final displayed = List<ToolCatalogEntry>.of(entries);
  displayed.sort((a, b) {
    final group = a.launcherGroup.index.compareTo(b.launcherGroup.index);
    if (group != 0) return group;
    final label = normalizedLabels[a]!.compareTo(normalizedLabels[b]!);
    return label != 0 ? label : a.toolId.compareTo(b.toolId);
  });
  return displayed;
}

/// המרווח בקצה ימין שמפנה מקום לפס הגלילה, כדי שלא יעלה על הקוביות. הפס
/// מוצמד לימין בכל כיוון (EdgeScrollbarBehavior.right), ולכן גם המרווח פיזי (q10 Q16 A).
@visibleForTesting
const double kToolGridScrollbarGutter = 14;

/// מספר העמודות ברשת לרוחב נתון. הרוחב שמועבר הוא זה שנשאר לקוביות — כלומר
/// לאחר הפחתת [kToolGridScrollbarGutter].
@visibleForTesting
int toolGridColumns(double width) => ToolTileMetrics.columnsFor(width);

/// האינדקס המסומן הבא בניווט מקלדת. `-1` = אין סימון, והחץ הראשון מסמן את
/// הקובייה הראשונה.
@visibleForTesting
int nextHighlightIndex({
  required int current,
  required int delta,
  required int total,
}) {
  if (total <= 0) return 0;
  // ממצב "אין סימון" כל חץ מסמן את הקובייה הראשונה, ולא מדלג delta קוביות.
  if (current < 0) return 0;
  return (current + delta).clamp(0, total - 1);
}

/// האינדקס המסומן אחרי חץ למעלה או למטה. כל קבוצה ([groupSizes]) היא רשת
/// נפרדת שהשורות שלה מתחילות מחדש, ולכן התנועה היא לאותה עמודה בשורה הסמוכה,
/// גם בקבוצה הבאה או הקודמת; בשורה קצרה יותר — לקובייה האחרונה בה.
@visibleForTesting
int nextVerticalHighlightIndex({
  required int current,
  required bool down,
  required List<int> groupSizes,
  required int columns,
}) {
  final total = groupSizes.fold(0, (sum, size) => sum + size);
  if (total <= 0) return 0;
  if (current < 0) return 0;
  var group = 0;
  var start = 0;
  while (current - start >= groupSizes[group]) {
    start += groupSizes[group++];
  }
  final index = current - start;
  final column = index % columns;
  final row = index ~/ columns + (down ? 1 : -1);
  if (row >= 0 && row * columns < groupSizes[group]) {
    return start + math.min(row * columns + column, groupSizes[group] - 1);
  }
  if (down && group + 1 < groupSizes.length) {
    return start +
        groupSizes[group] +
        math.min(column, groupSizes[group + 1] - 1);
  }
  if (!down && group > 0) {
    final size = groupSizes[group - 1];
    final lastRow = (size - 1) ~/ columns;
    return start - size + math.min(lastRow * columns + column, size - 1);
  }
  return current;
}

/// האם שתי רשומות שייכות לאותה קבוצת תצוגה, כלומר האם מותר לסדר ביניהן.
@visibleForTesting
bool canReorderBetween(ToolCatalogEntry source, ToolCatalogEntry target) =>
    source.toolId != target.toolId &&
    source.launcherGroup == target.launcherGroup;

/// האם מותר לקבץ את [source] עם [target]. תיקייה יכולה להכיל גם תוספים
/// מאושרים וגם כאלה שלא אושרו, אבל לא כלים מובנים עם תוספים.
@visibleForTesting
bool canGroupBetween(ToolCatalogEntry source, ToolCatalogEntry target) =>
    source is! PluginGroupCatalogEntry &&
    source.toolId != target.toolId &&
    source.isPlugin == target.isPlugin;

/// פעולה בתפריט הקובייה. מקור אמת אחד — נצרך גם בכפתור ⋯ וגם בבדיקות.
/// [onTap] ריק (`null`) = הפעולה מוצגת מעומעמת (למשל הזזה בקצה הקבוצה).
/// [children] הופך את הפעולה לתת-תפריט, ואז [onTap] אינו בשימוש.
@visibleForTesting
class ToolTileAction {
  final IconData icon;
  final String label;
  final VoidCallback? onTap;
  final bool isDestructive;

  /// מפריד מעל הפעולה — מפריד את הפעולות ההרסניות משאר התפריט.
  final bool dividerBefore;

  final List<ToolTileAction>? children;

  const ToolTileAction({
    required this.icon,
    required this.label,
    required this.onTap,
    this.isDestructive = false,
    this.dividerBefore = false,
    this.children,
  });
}

/// מכשיר מגע: גרירה בלחיצה ארוכה, ובלי פוקוס אוטומטי שפותח את המקלדת.
bool get _isTouchPlatform => switch (defaultTargetPlatform) {
  TargetPlatform.android || TargetPlatform.iOS => true,
  _ => false,
};

/// תוכן פאנל הכלים: חיפוש למעלה, ומתחתיו רשת קוביות מקובצת.
class ToolsLauncherPanel extends StatefulWidget {
  final ValueChanged<ToolCatalogEntry> onToolSelected;
  final VoidCallback onClose;

  /// `null` — לפי [PluginDevToolsMode.enabled] (debug או דגל `--dev-plugins`).
  final bool? showDevTools;

  final ToolsLauncherSection section;

  const ToolsLauncherPanel({
    super.key,
    required this.onToolSelected,
    required this.onClose,
    this.showDevTools,
    this.section = ToolsLauncherSection.tools,
  });

  @override
  State<ToolsLauncherPanel> createState() => _ToolsLauncherPanelState();
}

class _ToolsLauncherPanelState extends State<ToolsLauncherPanel> {
  final TextEditingController _searchController = TextEditingController();
  final ScrollController _gridScrollController = ScrollController();
  final _gridSectionKeys = <GlobalKey>[];
  late final FocusNode _searchFocusNode = FocusNode(
    onKeyEvent: _handleSearchFieldKey,
  );
  final _panelFocusNode = FocusNode();
  String _normalizedQuery = '';
  late ToolSortMode _sortMode;
  late final StreamSubscription<ToolSortMode> _sortModeChanges;
  int _sortModeRevision = 0;
  String? _activeGroupId;
  // issue #7922: הקשה שעצרה גלילה בתנופה אינה הקשה על הרקע.
  bool _scrollJustStopped = false;
  bool _ignoreBackgroundTap = false;
  Map<String, PluginGroup> _groupsById = const {};
  Map<String, PluginGroup> _groupsByPluginId = const {};
  Map<String, PluginGroup> _groupsByToolId = const {};
  bool _groupsLoaded = false;

  /// הקובייה שנגררת כרגע; בתוך קבוצה היא הופכת את שורת הניווט ליעד הוצאה.
  ToolCatalogEntry? _draggingEntry;

  /// הקובייה המסומנת בניווט מקלדת, כאינדקס ברשימה המסוננת השטוחה.
  /// `-1` = אין סימון, כדי שלא ייראה כאילו הכלי הראשון נבחר.
  int _highlightedIndex = -1;
  List<ToolCatalogEntry> _keyboardEntries = const [];
  int _keyboardColumns = 2;

  /// מידות אזור הרשת בפריסה האחרונה.
  Size? _gridSize;

  /// הכלי שזז אחרון ומספר ההזזה — מריצים פעימת הדגשה על הקובייה שזזה.
  String? _movedToolId;
  int _moveNonce = 0;

  /// הסדר ששוגר וטרם חזר מה-bloc. בסיס לחישוב הזזה נוספת שמגיעה לפני שהמצב
  /// התיישר. `null` = אין שיגור באוויר.
  List<String>? _pendingBuiltInOrder;
  List<String>? _pendingPluginOrder;

  /// אזור הרשת כולו — קצוותיו הם אזורי גלילת הקצה בזמן גרירה.
  final GlobalKey _gridAreaKey = GlobalKey();

  /// מסמן אפס-גובה אחרי הקובייה האחרונה — הגבול שמתחתיו שחרור הוא "לסוף".
  final GlobalKey _gridEndKey = GlobalKey();

  /// גלילת הקצה בגרירה: הכיוון (1- למעלה, 1 למטה) והשעון שמניע אותה.
  double _autoScrollDirection = 0;
  Timer? _autoScrollTimer;

  /// הקובייה שמציגה קו "אחרי" כשהגרירה מרחפת בשטח הריק שמתחת לרשת.
  String? _endDropIndicatorId;

  /// דיאלוגי ההתקנה וטעינה מחדש מעבירים את רישום התוספים במצבי ביניים;
  /// הרשימה האחרונה שנטענה נשארת מוצגת כדי שהתוספים לא ייעלמו מהפאנל.
  PluginSystemLoaded? _lastLoadedPluginState;

  @override
  void initState() {
    super.initState();
    _sortMode = loadToolSortMode();
    _sortModeChanges = watchToolSortMode().listen(_applySortMode);
    context.read<PluginSystemBloc>().add(const LoadPluginGroups());
    // autofocus אינו עובד כאן: הפאנל נפתח בתוך FocusScope שכבר יש בו
    // focusedChild (מסך הקריאה), ואז בקשת ה-autofocus נזנחת.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      // במכשיר מגע הפוקוס פותח את המקלדת הווירטואלית בכל פתיחה (#6062).
      if (mounted && !_isTouchPlatform) _searchFocusNode.requestFocus();
    });
  }

  @override
  void dispose() {
    unawaited(_sortModeChanges.cancel());
    _autoScrollTimer?.cancel();
    _searchController.dispose();
    _gridScrollController.dispose();
    _searchFocusNode.dispose();
    _panelFocusNode.dispose();
    super.dispose();
  }

  Future<void> _installPlugin() async {
    await pickAndInstallPluginArchive(context);
  }

  Future<void> _loadDevPlugin() async {
    final verified = await verifySaferModePassword(context);
    if (!verified || !mounted) return;
    final rootPath = await withFilePickerOwner(
      context,
      (picker) => picker.getDirectoryPath(
        windowsOptions: modalWindowsOptions(context),
        linuxOptions: kModalLinuxOptions,
      ),
      directoryPurpose: 'plugins.development',
    );
    if (rootPath == null || !mounted) return;
    context.read<PluginSystemBloc>().add(
      LoadDevelopmentPluginRequested(rootPath),
    );
  }

  Future<void> _loadLocalhostPlugin() async {
    final verified = await verifySaferModePassword(context);
    if (!verified || !mounted) return;
    final bloc = context.read<PluginSystemBloc>();
    final url = await showInputDialog(
      context: context,
      title: context.settingsText('טעינת תוסף מ-localhost'),
      labelText: 'Base URL',
      hintText: 'http://localhost:3000',
      initialValue: 'http://localhost:3000',
      cancelText: context.settingsText('ביטול'),
      confirmText: context.settingsText('טען'),
    );
    if (url == null || url.isEmpty) return;
    bloc.add(LoadLocalhostPluginRequested(url));
  }

  void _moveHighlight(int delta, int total) {
    if (total == 0) return;
    _setHighlight(
      nextHighlightIndex(
        current: _highlightedIndex,
        delta: delta,
        total: total,
      ),
    );
  }

  void _moveHighlightVertically(
    List<ToolCatalogEntry> entries,
    int columns, {
    required bool down,
  }) {
    if (entries.isEmpty) return;
    _setHighlight(
      nextVerticalHighlightIndex(
        current: _highlightedIndex,
        down: down,
        groupSizes: [
          for (final group in groupToolEntries(entries)) group.entries.length,
        ],
        columns: columns,
      ),
    );
  }

  void _setHighlight(int index) {
    setState(() => _highlightedIndex = index);
    WidgetsBinding.instance.addPostFrameCallback(_revealHighlightedTile);
  }

  bool get _isExtensions => widget.section == ToolsLauncherSection.extensions;

  /// המקום שמתחת לרשת: לסרגל התוספים הצף, או השוליים כשאין סרגל.
  double get _gridBottomInset => _isExtensions
      ? AppDensity.of(context).fieldHeight +
            AppTokens.spaceSM +
            AppTokens.spaceMD
      : AppTokens.spaceMD;

  /// שינוי במידות הרשת מזיז את הקובייה המסומנת, וההיסט נשאר בפיקסלים: בלי
  /// חשיפה Enter היה מפעיל כלי שאינו נראה.
  void _revealAfterResize(Size size) {
    if (_gridSize == size) return;
    _gridSize = size;
    if (_highlightedIndex >= 0) {
      WidgetsBinding.instance.addPostFrameCallback(_revealHighlightedTile);
    }
  }

  void _revealHighlightedTile(Duration _) {
    if (!mounted ||
        _highlightedIndex < 0 ||
        !_gridScrollController.hasClients) {
      return;
    }
    final position = _gridScrollController.position;
    var indexInSection = _highlightedIndex;
    for (final key in _gridSectionKeys) {
      final grid = key.currentWidget as SliverGrid?;
      if (grid == null) break;
      final count = grid.delegate.estimatedChildCount!;
      if (indexInSection >= count) {
        indexInSection -= count;
        continue;
      }
      // פריסת הרשת כוללת את מיקום הקובייה גם כשהיא מחוץ למטמון הגלילה.
      final renderGrid =
          key.currentContext!.findRenderObject() as RenderSliverGrid;
      final constraints = renderGrid.constraints;
      final layout = grid.gridDelegate.getLayout(constraints);
      final tile = layout.getGeometryForChildIndex(indexInSection);
      final top = constraints.precedingScrollExtent + tile.scrollOffset;
      final leading = top - AppShadows.scrollEdgeExtent;
      final trailing =
          top +
          tile.mainAxisExtent +
          _gridBottomInset -
          position.viewportDimension;
      final target = position.pixels
          .clamp(math.min(leading, trailing), math.max(leading, trailing))
          .clamp(position.minScrollExtent, position.maxScrollExtent)
          .toDouble();
      if (target != position.pixels) position.jumpTo(target);
      return;
    }
  }

  void _activateHighlighted(List<ToolCatalogEntry> entries) {
    if (entries.isEmpty) return;
    _activateEntry(entries[_highlightedIndex.clamp(0, entries.length - 1)]);
  }

  void _activateEntry(ToolCatalogEntry entry) {
    if (entry is! PluginGroupCatalogEntry) {
      widget.onToolSelected(entry);
      return;
    }
    setState(() {
      _activeGroupId = entry.group.id;
      _normalizedQuery = '';
      _searchController.clear();
      _highlightedIndex = -1;
    });
    _resetGridFocus();
  }

  void _leaveGroup() {
    setState(() {
      _activeGroupId = null;
      _highlightedIndex = -1;
    });
    _resetGridFocus();
  }

  // issue #7922: בתוך תיקייה, לחיצה על הרקע הריק (לא על קובייה או כפתור)
  // יוצאת ממנה, כמו תיקייה בתפריט התחל של Windows. קובייה וכפתור זוכים בזירת
  // המחוות, וגרירה ולחיצה ימנית אינן הקשה. אינן הקשה על הרקע גם: הקשה שעוצרת
  // גלילה בתנופה (מגע), שבה הגלילה מתעלמת מהקוביות, ולחיצה ברצועת פס הגלילה
  // בימין הפיזי (kToolGridScrollbarGutter), כי גרירת האגודל מוותרת על לחיצה
  // בלי תזוזה.
  Widget _leaveGroupOnBackgroundTap({
    required bool inGroup,
    required Widget child,
  }) => LayoutBuilder(
    builder: (context, constraints) =>
        NotificationListener<ScrollEndNotification>(
          // נשלחת בתוך טיפול הגלילה בלחיצה עצמה, לפני ה-Listener שמעל.
          onNotification: (_) {
            _scrollJustStopped = true;
            scheduleMicrotask(() => _scrollJustStopped = false);
            return false;
          },
          child: Listener(
            onPointerDown: (event) => _ignoreBackgroundTap =
                _scrollJustStopped ||
                event.localPosition.dx >=
                    constraints.maxWidth - kToolGridScrollbarGutter,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: inGroup
                  ? () {
                      if (!_ignoreBackgroundTap) _leaveGroup();
                    }
                  : null,
              child: child,
            ),
          ),
        ),
  );

  void _resetGridFocus() {
    _onDragEnded();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (_gridScrollController.hasClients) _gridScrollController.jumpTo(0);
      (_isTouchPlatform ? _panelFocusNode : _searchFocusNode).requestFocus();
    });
  }

  KeyEventResult _handleKey(
    KeyEvent event,
    List<ToolCatalogEntry> entries,
    int columns,
  ) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    switch (event.logicalKey) {
      case LogicalKeyboardKey.escape:
        _activeGroupId == null ? widget.onClose() : _leaveGroup();
        return KeyEventResult.handled;
      case LogicalKeyboardKey.arrowDown:
        _moveHighlightVertically(entries, columns, down: true);
        return KeyEventResult.handled;
      case LogicalKeyboardKey.arrowUp:
        _moveHighlightVertically(entries, columns, down: false);
        return KeyEventResult.handled;
      // ב-RTL הקובייה הבאה נמצאת משמאל, ולכן החיצים מתהפכים ביחס ל-LTR.
      case LogicalKeyboardKey.arrowLeft:
        _moveHighlight(1, entries.length);
        return KeyEventResult.handled;
      case LogicalKeyboardKey.arrowRight:
        _moveHighlight(-1, entries.length);
        return KeyEventResult.handled;
      case LogicalKeyboardKey.enter:
      case LogicalKeyboardKey.numpadEnter:
        _activateHighlighted(entries);
        return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  KeyEventResult _handleSearchFieldKey(FocusNode _, KeyEvent event) =>
      _handleKey(event, _keyboardEntries, _keyboardColumns);

  // ── סידור מחדש ──────────────────────────────────────────────────────────────

  /// סידור אפשרי רק במצב האישי וברשימה המלאה: בחיפוש או במיון א–ב,
  /// "השכן" על המסך אינו השכן האמיתי בסדר השמור.
  bool get _isReorderEnabled =>
      _sortMode == ToolSortMode.personal && _normalizedQuery.isEmpty;

  Future<void> _runGuarded(FutureOr<void> Function() action) async {
    if (shouldRequireSaferModePassword(context)) {
      if (!await verifySaferModePassword(context) || !mounted) return;
    }
    await action();
  }

  void _reorder({
    required ToolCatalogEntry source,
    required ToolCatalogEntry target,
    required bool placeAfter,
  }) {
    if (!_isReorderEnabled || !canReorderBetween(source, target)) return;
    if (shouldRequireSaferModePassword(context)) {
      unawaited(
        _reorderAfterVerification(
          source: source,
          target: target,
          placeAfter: placeAfter,
        ),
      );
      return;
    }
    _dispatchReorder(source: source, target: target, placeAfter: placeAfter);
  }

  Future<void> _reorderAfterVerification({
    required ToolCatalogEntry source,
    required ToolCatalogEntry target,
    required bool placeAfter,
  }) async {
    final groupId = _activeGroupId;
    final sortModeRevision = _sortModeRevision;
    if (!await verifySaferModePassword(context) ||
        !mounted ||
        !_isReorderEnabled ||
        groupId != _activeGroupId ||
        sortModeRevision != _sortModeRevision) {
      return;
    }
    _dispatchReorder(source: source, target: target, placeAfter: placeAfter);
  }

  void _dispatchReorder({
    required ToolCatalogEntry source,
    required ToolCatalogEntry target,
    required bool placeAfter,
  }) {
    final pluginBloc = context.read<PluginSystemBloc>();
    final settingsBloc = context.read<SettingsBloc>();
    final groupId = _activeGroupId;
    final sortModeRevision = _sortModeRevision;
    // שיגור מושהה לפריים הבא: הרשת נבנית בתוך LayoutBuilder, ושיגור בזמן
    // הבנייה מפיל את Flutter על הפעלה-מחדש של רכיבי Overlay.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted ||
          !_isReorderEnabled ||
          groupId != _activeGroupId ||
          sortModeRevision != _sortModeRevision) {
        return;
      }
      if (source.isPlugin) {
        final pluginState = pluginBloc.state;
        if (pluginState is! PluginSystemLoaded) return;
        // הסדר ששוגר לפני רגע הוא הבסיס עד שה-bloc מתיישר, אחרת הזזה שנייה
        // מהירה מחושבת מהסדר הישן ומוחקת את הראשונה.
        final base =
            _pendingPluginOrder ??
            pluginState.plugins.map((plugin) => plugin.pluginId).toList();
        final withinGroup = groupId == null
            ? null
            : _keyboardEntries.map((entry) => entry.toolId).toList();
        final ordered = reorderPluginLauncherEntries(
          base,
          source,
          target,
          placeAfter: placeAfter,
          withinGroup: withinGroup,
        );
        _pendingPluginOrder = ordered;
        pluginBloc.add(ReorderPluginsRequested(ordered));
      } else {
        final base = orderedBuiltInTools(
          _pendingBuiltInOrder ?? settingsBloc.state.builtInToolsOrder,
        ).map((meta) => meta.toolId).toList();
        final ordered = reorderPluginLauncherEntries(
          base,
          source,
          target,
          placeAfter: placeAfter,
          withinGroup: groupId == null
              ? null
              : _keyboardEntries.map((entry) => entry.toolId).toList(),
        );
        _pendingBuiltInOrder = ordered;
        settingsBloc.add(UpdateBuiltInToolsOrder(ordered));
      }
      setState(() {
        _movedToolId = source.toolId;
        _moveNonce++;
      });
    });
  }

  // ── שחרור בשטח הריק וגלילת קצה בגרירה ───────────────────────────────────────

  /// היעד לשחרור בשטח הריק: הקובייה האחרונה בקבוצה של [source], או `null`
  /// כשהמקור כבר אחרון ואין מה להזיז.
  ToolCatalogEntry? _endOfGroupTarget(ToolCatalogEntry source) {
    if (!_isReorderEnabled ||
        !_keyboardEntries.any(
          (entry) =>
              entry.toolId == source.toolId &&
              entry.launcherGroup == source.launcherGroup &&
              (entry is! PluginGroupCatalogEntry || entry.members.isNotEmpty),
        )) {
      return null;
    }
    final last = _keyboardEntries.lastWhereOrNull(
      (entry) =>
          entry.launcherGroup == source.launcherGroup &&
          (entry is! PluginGroupCatalogEntry || entry.members.isNotEmpty),
    );
    return (last == null || last.toolId == source.toolId) ? null : last;
  }

  /// האם הסמן אחרי הקובייה האחרונה — מתחת לרשת או בתא ריק בשורה האחרונה.
  bool _isAfterGridTiles(Offset globalPointer) {
    final box = _gridEndKey.currentContext?.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return false;
    final pointer = box.globalToLocal(globalPointer);
    if (pointer.dy >= 0) return true;
    final gridContext = _gridSectionKeys
        .lastWhereOrNull((key) => key.currentContext != null)
        ?.currentContext;
    if (gridContext == null) return false;
    final grid = gridContext.widget as SliverGrid;
    final constraints =
        (gridContext.findRenderObject() as RenderSliverGrid).constraints;
    final lastTile = grid.gridDelegate
        .getLayout(constraints)
        .getGeometryForChildIndex(grid.delegate.estimatedChildCount! - 1);
    if (pointer.dy < -lastTile.mainAxisExtent) return false;
    return Directionality.of(context) == TextDirection.rtl
        ? pointer.dx < lastTile.crossAxisOffset
        : pointer.dx > lastTile.crossAxisOffset + lastTile.crossAxisExtent;
  }

  ToolCatalogEntry? _endOfGridDropTarget(
    DragTargetDetails<ToolCatalogEntry> details,
  ) => _isAfterGridTiles(details.offset)
      ? _endOfGroupTarget(details.data)
      : null;

  void _moveOverGrid(DragTargetDetails<ToolCatalogEntry> details) {
    final target = _endOfGridDropTarget(details);
    _setEndDropIndicator(target?.toolId);
    _updateDragAutoScroll(details.offset);
  }

  void _dropAtEndOfGroup(DragTargetDetails<ToolCatalogEntry> details) {
    final target = _endOfGridDropTarget(details);
    _onDragEnded();
    if (target == null) return;
    _reorder(source: details.data, target: target, placeAfter: true);
  }

  void _setEndDropIndicator(String? toolId) {
    if (toolId == _endDropIndicatorId) return;
    setState(() => _endDropIndicatorId = toolId);
  }

  void _onDragEnded() {
    _setEndDropIndicator(null);
    _stopDragAutoScroll();
  }

  /// מזניק או עוצר את גלילת הקצה לפי מיקום הסמן באזור הרשת.
  void _updateDragAutoScroll(Offset globalPointer) {
    if (!_isReorderEnabled) return;
    final box = _gridAreaKey.currentContext?.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return _stopDragAutoScroll();
    final dy = box.globalToLocal(globalPointer).dy;
    var direction = 0.0;
    if (dy < _kGridAutoScrollEdge) {
      direction = -1;
    } else if (dy > box.size.height - _kGridAutoScrollEdge) {
      direction = 1;
    }
    if (direction == 0) return _stopDragAutoScroll();
    _autoScrollDirection = direction;
    _autoScrollTimer ??= Timer.periodic(
      _kGridAutoScrollTick,
      _onAutoScrollTick,
    );
  }

  void _onAutoScrollTick(Timer _) {
    if (!_gridScrollController.hasClients) return _stopDragAutoScroll();
    final position = _gridScrollController.position;
    final target =
        (position.pixels + _autoScrollDirection * _kGridAutoScrollStep).clamp(
          position.minScrollExtent,
          position.maxScrollExtent,
        );
    if (target == position.pixels) return _stopDragAutoScroll();
    position.jumpTo(target);
  }

  void _stopDragAutoScroll() {
    _autoScrollTimer?.cancel();
    _autoScrollTimer = null;
    _autoScrollDirection = 0;
  }

  /// מנקה את הסדר הממתין ברגע שה-bloc התיישר עליו. חייב לקרות ב-build, כי שם
  /// מגיע ה-state המעודכן.
  void _clearSettledPendingOrders(
    SettingsState settingsState,
    PluginSystemState pluginState,
  ) {
    final pendingBuiltIn = _pendingBuiltInOrder;
    if (pendingBuiltIn != null &&
        const ListEquality<String>().equals(
          settingsState.builtInToolsOrder,
          pendingBuiltIn,
        )) {
      _pendingBuiltInOrder = null;
    }
    final pendingPlugins = _pendingPluginOrder;
    if (pendingPlugins != null && pluginState is PluginSystemLoaded) {
      final current = pluginState.plugins
          .map((plugin) => plugin.pluginId)
          .toList();
      // גם כשקבוצת התוספים עצמה השתנתה (התקנה, הסרה, כישלון בשמירה) הבסיס
      // הממתין אינו רלוונטי — אחרת הוא היה נשאר לנצח ומשגר סדר חסר מזהה.
      if (const ListEquality<String>().equals(current, pendingPlugins) ||
          !const SetEquality<String>().equals(
            current.toSet(),
            pendingPlugins.toSet(),
          )) {
        _pendingPluginOrder = null;
      }
    }
  }

  /// פעולות הקובייה, בסדר שבו הן מוצגות בתפריט ⋯.
  List<ToolTileAction> _tileActions(
    ToolCatalogEntry entry, {
    required VoidCallback? onMoveEarlier,
    required VoidCallback? onMoveLater,
    required VoidCallback? onMoveToStart,
    required VoidCallback? onMoveToEnd,
  }) {
    final plugin = entry.plugin;
    final folder = entry is PluginGroupCatalogEntry ? entry.group : null;
    return [
      ToolTileAction(
        icon: FluentIcons.re_order_dots_vertical_24_regular,
        label: 'הזזה',
        onTap: null,
        children: [
          // החץ מתהפך ב-RTL (matchTextDirection), כך שיצביע לכיוון ההזזה בפועל.
          ToolTileAction(
            icon: FluentIcons.arrow_left_24_regular,
            label: 'הזז אחורה',
            onTap: onMoveEarlier,
          ),
          ToolTileAction(
            icon: FluentIcons.arrow_right_24_regular,
            label: 'הזז קדימה',
            onTap: onMoveLater,
          ),
          ToolTileAction(
            icon: FluentIcons.arrow_previous_24_regular,
            label: 'הזז לתחילה',
            onTap: onMoveToStart,
          ),
          ToolTileAction(
            icon: FluentIcons.arrow_next_24_regular,
            label: 'הזז לסוף',
            onTap: onMoveToEnd,
          ),
        ],
      ),
      if (folder != null) ...[
        ToolTileAction(
          icon: FluentIcons.edit_24_regular,
          label: 'עריכת קבוצה',
          onTap: _groupsLoaded
              ? () => unawaited(
                  _runGuarded(
                    () => showPluginGroupEditor(context, group: folder),
                  ),
                )
              : null,
        ),
        ToolTileAction(
          icon: FluentIcons.folder_open_24_regular,
          label: 'פירוק קבוצה',
          onTap: _groupsLoaded
              ? () => unawaited(_runGuarded(() => _dissolveGroup(folder)))
              : null,
        ),
      ] else ...[
        ToolTileAction(
          icon: FluentIcons.folder_arrow_right_24_regular,
          label: 'העבר לקבוצה',
          onTap: _groupsLoaded
              ? () => unawaited(
                  _runGuarded(
                    () => showMovePluginToGroupDialog(
                      context,
                      entry.toolId,
                      section: _sectionOf(entry),
                    ),
                  ),
                )
              : null,
        ),
        ToolTileAction(
          icon: FluentIcons.folder_add_24_regular,
          label: 'קבוצה חדשה…',
          onTap: _groupsLoaded
              ? () => unawaited(
                  _runGuarded(
                    () => showPluginGroupEditor(
                      context,
                      section: _sectionOf(entry),
                      initialPluginIds: [entry.toolId],
                    ),
                  ),
                )
              : null,
        ),
        if (_groupOf(entry) != null)
          ToolTileAction(
            icon: FluentIcons.subtract_circle_24_regular,
            label: 'הוצא מהקבוצה',
            onTap: _groupsLoaded
                ? () => unawaited(_runGuarded(() => _moveToGroup(entry, null)))
                : null,
          ),
        if (plugin != null)
          ToolTileAction(
            icon: FluentIcons.shield_24_regular,
            label: 'ניהול הרשאות',
            onTap: () => unawaited(
              _runGuarded(() => showPluginSettingsDialog(context, plugin)),
            ),
          ),
        ToolTileAction(
          icon: _isPinnedToNavRail(entry)
              ? FluentIcons.pin_off_24_regular
              : FluentIcons.pin_24_regular,
          label: _isPinnedToNavRail(entry)
              ? 'הסר מסרגל הניווט'
              : 'הצמד לסרגל הניווט',
          onTap: () => unawaited(_runGuarded(() => _togglePinToNavRail(entry))),
        ),
        ToolTileAction(
          // תוסף מוצמד לסרגל הניווט נשאר בקטלוג גם כשהוא מוסתר, ולכן התווית
          // חייבת לשקף את מצבו בפועל — אחרת הלחיצה הבאה מחזירה אותו בשקט.
          icon: (plugin?.showInTools ?? true)
              ? FluentIcons.eye_off_24_regular
              : FluentIcons.eye_24_regular,
          label: (plugin?.showInTools ?? true) ? 'הסתר מהממשק' : 'הצג בממשק',
          onTap: () => unawaited(_runGuarded(() => _hideFromInterface(entry))),
        ),
        if (plugin != null)
          ToolTileAction(
            icon: plugin.savedEnabled
                ? FluentIcons.pause_circle_24_regular
                : FluentIcons.play_circle_24_regular,
            label: plugin.savedEnabled ? 'השבת' : 'הפעל',
            onTap: () => unawaited(
              _runGuarded(() => togglePluginEnabled(context, plugin)),
            ),
          ),
        if (plugin != null)
          ToolTileAction(
            icon: FluentIcons.arrow_reset_24_regular,
            label: 'איפוס נתוני התוסף',
            isDestructive: true,
            dividerBefore: true,
            onTap: () => unawaited(
              _runGuarded(() => showResetPluginDataDialog(context, plugin)),
            ),
          ),
        if (plugin != null)
          ToolTileAction(
            icon: FluentIcons.delete_24_regular,
            label: 'מחק תוסף',
            isDestructive: true,
            onTap: () => unawaited(
              _runGuarded(() => showDeletePluginDialog(context, plugin)),
            ),
          ),
      ],
    ];
  }

  PluginGroupSection _sectionOf(ToolCatalogEntry entry) =>
      entry.isPlugin ? PluginGroupSection.plugins : PluginGroupSection.tools;

  /// מפתח לפי מקטע: תוסף רשאי לשאת מזהה זהה לכלי מובנה.
  PluginGroup? _groupOf(ToolCatalogEntry entry) =>
      entry is PluginGroupCatalogEntry
      ? null
      : (entry.isPlugin ? _groupsByPluginId : _groupsByToolId)[entry.toolId];

  Future<void> _dissolveGroup(PluginGroup group) async {
    final bloc = context.read<PluginSystemBloc>();
    final confirmed = await showTwoActionsDialog(
      context: context,
      title: context.settingsText('פירוק קבוצה'),
      content: group.isToolsSection
          ? context.settingsText('הכלים יחזרו לרשימה הראשית.')
          : context.settingsText(
              'התוספים יישארו מותקנים ויחזרו לרשימה הראשית.',
            ),
      confirmText: context.settingsText('פירוק קבוצה'),
      icon: FluentIcons.folder_open_24_regular,
    );
    if (confirmed == true && !bloc.isClosed) {
      bloc.add(DeletePluginGroupRequested(group.id));
    }
  }

  /// מעביר פריט לקבוצה ([target] ריק = מוציא ממנה), ואחרי השמירה מדגיש
  /// את מקום הנחיתה ומכריז עליו לקורא המסך.
  Future<void> _moveToGroup(ToolCatalogEntry entry, PluginGroup? target) async {
    final view = View.of(context);
    final direction = Directionality.of(context);
    final itemLabel = _toolLabel(
      entry,
      SettingsTextScope.languageOfStatic(context),
    );
    final announcement = target == null
        ? context.settingsText(
            '{item} הוצא מהקבוצה',
            args: {'item': itemLabel},
          )
        : context.settingsText(
            '{item} נוסף ל{group}',
            args: {'item': itemLabel, 'group': target.name},
          );
    final saved = await movePluginGroupMember(
      context,
      memberId: entry.toolId,
      groupId: target?.id,
      section: _sectionOf(entry),
    );
    if (!saved || !mounted) return;
    // הקובייה שיצאה מהקבוצה נבנית רק בפריים הבא; פעימה לפני כן לא תיראה.
    await WidgetsBinding.instance.endOfFrame;
    if (!mounted) return;
    setState(() {
      _movedToolId = target == null
          ? entry.toolId
          : PluginGroupCatalogEntry.toolIdFor(target);
      _moveNonce++;
    });
    unawaited(SemanticsService.sendAnnouncement(view, announcement, direction));
  }

  void _groupDrop(ToolCatalogEntry source, ToolCatalogEntry target) {
    _onDragEnded();
    if (!_isReorderEnabled ||
        !_groupsLoaded ||
        !canGroupBetween(source, target)) {
      return;
    }
    if (target is PluginGroupCatalogEntry) {
      unawaited(_runGuarded(() => _moveToGroup(source, target.group)));
    } else {
      unawaited(
        _runGuarded(
          () => showPluginGroupEditor(
            context,
            section: _sectionOf(target),
            initialPluginIds: [target.toolId, source.toolId],
          ),
        ),
      );
    }
  }

  bool _canDropOutOfGroup(ToolCatalogEntry entry) =>
      _groupsLoaded &&
      _activeGroupId != null &&
      _groupOf(entry)?.id == _activeGroupId;

  void _dropOutOfGroup(ToolCatalogEntry entry) {
    _onTileDragFinished();
    if (!_canDropOutOfGroup(entry)) return;
    unawaited(
      _runGuarded(() async {
        if (!_canDropOutOfGroup(entry)) return;
        _leaveGroup();
        await _moveToGroup(entry, null);
      }),
    );
  }

  void _onTileDragStarted(ToolCatalogEntry entry) {
    if (_draggingEntry != entry) setState(() => _draggingEntry = entry);
  }

  void _onTileDragFinished() {
    if (mounted && _draggingEntry != null) {
      setState(() => _draggingEntry = null);
    }
  }

  bool _isPinnedToNavRail(ToolCatalogEntry entry) =>
      entry.plugin?.pinnedToNavRail ??
      context.read<SettingsBloc>().state.builtInToolsPinnedToNavRail.contains(
        entry.toolId,
      );

  void _togglePinToNavRail(ToolCatalogEntry entry) {
    final plugin = entry.plugin;
    if (plugin != null) {
      togglePluginPinnedToNavRail(context, plugin);
      return;
    }
    final bloc = context.read<SettingsBloc>();
    final next = Set<String>.from(bloc.state.builtInToolsPinnedToNavRail);
    if (!next.add(entry.toolId)) next.remove(entry.toolId);
    bloc.add(UpdateBuiltInToolsPinnedToNavRail(next));
  }

  void _hideFromInterface(ToolCatalogEntry entry) {
    final plugin = entry.plugin;
    if (plugin != null) {
      togglePluginShowInTools(context, plugin);
      return;
    }
    final bloc = context.read<SettingsBloc>();
    final next = Set<String>.from(bloc.state.hiddenBuiltInToolIds)
      ..add(entry.toolId);
    bloc.add(UpdateHiddenBuiltInToolIds(next));
  }

  @override
  Widget build(BuildContext context) {
    final settingsState = context.watch<SettingsBloc>().state;
    final currentPluginState = context.watch<PluginSystemBloc>().state;
    if (currentPluginState is PluginSystemLoaded) {
      _lastLoadedPluginState = currentPluginState;
    }
    final pluginState = _lastLoadedPluginState ?? currentPluginState;
    final pluginGroups = pluginState is PluginSystemLoaded
        ? pluginState.groups
        : const <PluginGroup>[];
    _groupsLoaded =
        pluginState is PluginSystemLoaded && pluginState.groupsLoaded;
    _groupsById = {for (final group in pluginGroups) group.id: group};
    _groupsByPluginId = {
      for (final group in pluginGroups)
        if (!group.isToolsSection)
          for (final pluginId in group.pluginIds) pluginId: group,
    };
    _groupsByToolId = {
      for (final group in pluginGroups)
        if (group.isToolsSection)
          for (final toolId in group.pluginIds) toolId: group,
    };
    if (!_groupsById.containsKey(_activeGroupId)) _activeGroupId = null;
    final activeGroup = _groupsById[_activeGroupId];
    final allEntries = buildToolCatalog(
      hiddenBuiltInToolIds: settingsState.hiddenBuiltInToolIds,
      isOfflineMode: settingsState.isOfflineMode,
      pluginState: pluginState,
      builtInToolsOrder: settingsState.builtInToolsOrder,
      trustMarkOf: context.watch<PluginUpdatesCubit>().state.trustMarkFor,
    );
    _clearSettledPendingOrders(settingsState, pluginState);
    final collapsed = collapsePluginGroups(allEntries, pluginGroups);
    final sectionEntries = _normalizedQuery.isNotEmpty
        ? _filterToolEntries([
            ...allEntries,
            ...collapsed.whereType<PluginGroupCatalogEntry>(),
          ], _normalizedQuery)
        : activeGroup == null
        ? collapsed
        : allEntries.where((entry) => _groupOf(entry)?.id == activeGroup.id);
    final visibleEntries = orderedToolEntries(
      sectionEntries.where((entry) => entry.section == widget.section).toList(),
    );
    final entries = sortToolEntriesForDisplay(
      visibleEntries,
      _sortMode,
      language: SettingsTextScope.languageOf(context),
    );
    // הרשימה התקצרה (כלי הוסתר) — סימון שיצא מהטווח היה נשאר בלי חיווי, אבל
    // Enter היה פותח כלי אחר.
    if (_highlightedIndex >= entries.length) _highlightedIndex = -1;
    final openToolIds = _openToolIds(context.watch<TabsBloc>().state);
    _keyboardEntries = entries;
    final pluginsFooter = _isExtensions
        ? _PluginsFooter(
            hiddenOfflineCount: settingsState.isOfflineMode
                ? hiddenOfflinePluginCount(pluginState)
                : 0,
          )
        : null;

    final launcherContent = _isExtensions
        ? _leaveGroupOnBackgroundTap(
            inGroup: activeGroup != null,
            child: _buildExtensionsContent(
              entries,
              openToolIds,
              isOfflineMode: settingsState.isOfflineMode,
              footer: pluginsFooter!,
            ),
          )
        : _buildToolsContent(
            entries,
            openToolIds,
            activeGroup: activeGroup,
            mainList: collapsed.where((entry) => !entry.isPlugin).toList(),
          );
    // "כלים" מסתיימת אחרי הכלי האחרון; "הרחבות" ממלאת את הגובה.
    final contentFit = _isExtensions ? FlexFit.tight : FlexFit.loose;

    final panel = Column(
      mainAxisSize: _isExtensions ? MainAxisSize.max : MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _buildHeader(),
        Flexible(
          fit: contentFit,
          child: Padding(
            padding: EdgeInsets.fromLTRB(
              AppTokens.spaceMD,
              AppTokens.spaceMD,
              AppTokens.spaceMD,
              _isExtensions ? AppTokens.spaceMD : 0,
            ),
            child: Column(
              mainAxisSize: _isExtensions ? MainAxisSize.max : MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _buildSearchField(entries),
                const SizedBox(height: AppTokens.spaceMD),
                if (_isExtensions && activeGroup != null) ...[
                  _buildGroupNavigation(activeGroup, entries.length),
                  const SizedBox(height: AppTokens.spaceSM),
                ],
                Flexible(
                  fit: contentFit,
                  child: _isExtensions
                      ? Stack(
                          children: [
                            Positioned.fill(child: launcherContent),
                            PositionedDirectional(
                              bottom: AppTokens.spaceSM,
                              start: kToolGridScrollbarGutter,
                              child: _PluginsToolbar(
                                showDevTools:
                                    widget.showDevTools ??
                                    PluginDevToolsMode.enabled,
                                onInstall: _installPlugin,
                                onLoadFolder: _loadDevPlugin,
                                onLoadLocalhost: _loadLocalhostPlugin,
                              ),
                            ),
                          ],
                        )
                      : launcherContent,
                ),
              ],
            ),
          ),
        ),
      ],
    );
    return Focus(
      focusNode: _panelFocusNode,
      skipTraversal: true,
      onKeyEvent: (node, event) => node.hasPrimaryFocus
          ? _handleSearchFieldKey(node, event)
          : KeyEventResult.ignored,
      child: _isExtensions ? PluginDropZone(child: panel) : panel,
    );
  }

  Widget _buildExtensionsContent(
    List<ToolCatalogEntry> entries,
    Set<String> openToolIds, {
    required bool isOfflineMode,
    required Widget footer,
  }) {
    if (entries.isNotEmpty) {
      return LayoutBuilder(
        builder: (context, constraints) {
          _revealAfterResize(constraints.biggest);
          final gridWidth = constraints.maxWidth - kToolGridScrollbarGutter;
          return _buildGrid(
            entries,
            openToolIds,
            footer: footer,
            layout: (
              gridWidth: gridWidth,
              columns: toolGridColumns(gridWidth),
              rowExtent: null,
              gutter: kToolGridScrollbarGutter,
            ),
          );
        },
      );
    }
    // ההבהרה גוללת עם התוכן, כדי שבמסך נמוך לא תדחק את החיפוש מחוץ לחלון.
    return ScrollEdgeShadow(
      child: SingleChildScrollView(
        padding: EdgeInsets.only(bottom: _gridBottomInset),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const _IndependentPluginsNotice(),
            _buildEmptyState(isOfflineMode, scrollable: false),
            footer,
          ],
        ),
      ),
    );
  }

  /// הגובה והעמודות נקבעים לפי הרשימה הראשית [mainList], ולכן כניסה לתיקייה
  /// וחיפוש אינם משנים את גודל החלונית; מה שלא נכנס נגלל בתוכה.
  Widget _buildToolsContent(
    List<ToolCatalogEntry> entries,
    Set<String> openToolIds, {
    required PluginGroup? activeGroup,
    required List<ToolCatalogEntry> mainList,
  }) => LayoutBuilder(
    builder: (context, constraints) {
      final columns = ToolTileMetrics.balancedColumnsFor(
        constraints.maxWidth,
        mainList.length,
      );
      // תיקייה פתוחה צריכה מקום לשורת הניווט שלה ולשורת כלים.
      final minRows = mainList.any((entry) => entry is PluginGroupCatalogEntry)
          ? 2
          : 1;
      final height = math.min(
        _toolsGridHeight(
          math.max(minRows, (mainList.length / columns).ceil()),
          ToolTileMetrics.balancedRowExtentFor(constraints.maxWidth),
        ),
        constraints.maxHeight,
      );
      final content = entries.isEmpty
          ? SingleChildScrollView(
              padding: EdgeInsets.only(bottom: _gridBottomInset),
              child: _buildEmptyState(false, scrollable: false),
            )
          : _buildToolsGrid(
              entries,
              openToolIds,
              mainListLength: mainList.length,
            );
      final region = ConstrainedBox(
        constraints: BoxConstraints(
          minHeight: height,
          // הודעה על רשימה ריקה גבוהה משורת כלים אחת, ואסור שתיחתך.
          maxHeight: entries.isEmpty ? constraints.maxHeight : height,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          mainAxisAlignment: activeGroup == null
              ? MainAxisAlignment.center
              : MainAxisAlignment.start,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (activeGroup != null) ...[
              // שורת הניווט אינה רקע: לחיצה על שם התיקייה לא יוצאת ממנה.
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                excludeFromSemantics: true,
                onTap: () {},
                child: _buildGroupNavigation(activeGroup, entries.length),
              ),
              const SizedBox(height: AppTokens.spaceSM),
            ],
            Flexible(
              fit: entries.isEmpty ? FlexFit.loose : FlexFit.tight,
              child: content,
            ),
          ],
        ),
      );
      return _leaveGroupOnBackgroundTap(
        inGroup: activeGroup != null,
        child: region,
      );
    },
  );

  double _toolsGridHeight(int rows, double rowExtent) =>
      rows * rowExtent + (rows - 1) * AppTokens.spaceSM + _gridBottomInset;

  Widget _buildToolsGrid(
    List<ToolCatalogEntry> entries,
    Set<String> openToolIds, {
    required int mainListLength,
  }) => LayoutBuilder(
    builder: (context, constraints) {
      _revealAfterResize(constraints.biggest);
      _GridLayout layoutFor(double gutter) {
        final gridWidth = constraints.maxWidth - gutter;
        return (
          gridWidth: gridWidth,
          columns: ToolTileMetrics.balancedColumnsFor(
            gridWidth,
            mainListLength,
          ),
          rowExtent: ToolTileMetrics.balancedRowExtentFor(gridWidth),
          gutter: gutter,
        );
      }

      // רצועה לפס הגלילה רק כשיש מה לגלול; בלעדיה הקוביות ממורכזות.
      final full = layoutFor(0);
      final scrolls =
          _toolsGridHeight(
            (entries.length / full.columns).ceil(),
            full.rowExtent!,
          ) >
          constraints.maxHeight;
      return _buildGrid(
        entries,
        openToolIds,
        layout: scrolls ? layoutFor(kToolGridScrollbarGutter) : full,
      );
    },
  );

  Set<String> _openToolIds(TabsState state) => {
    for (final tab in state.tabs)
      for (final pane in leafPanes(tab))
        if (pane is ToolTab) pane.toolId,
  };

  Widget _buildHeader() {
    return AppDialogHeader(
      icon: _isExtensions
          ? FluentIcons.puzzle_piece_24_regular
          : FluentIcons.apps_24_regular,
      title: _isExtensions
          ? context.settingsText('הרחבות')
          : context.settingsText('כלים'),
      compact: true,
      closeTooltip: context.settingsText('סגור'),
      onClose: widget.onClose,
    );
  }

  Widget _buildSearchField(List<ToolCatalogEntry> entries) {
    final field = OtzariaSearchField(
      controller: _searchController,
      focusNode: _searchFocusNode,
      icon: OtzariaIcons.search_24_regular,
      hintText: _isExtensions
          ? context.settingsText('חיפוש תוסף')
          : context.settingsText('חיפוש כלי'),
      onChanged: _onQueryChanged,
      onClear: () => _onQueryChanged(''),
      onSubmitted: (_) => _activateHighlighted(entries),
    );

    return Row(
      children: [
        Expanded(child: field),
        const SizedBox(width: AppTokens.spaceXS),
        AppPopupMenuButton<ToolSortMode>(
          iconData: FluentIcons.arrow_sort_24_regular,
          tooltip: _isExtensions
              ? context.settingsText('סדר התוספים')
              : context.settingsText('סדר הכלים'),
          highlighted: _sortMode == ToolSortMode.alphabetical,
          initialValue: _sortMode,
          entries: [
            AppMenuEntry(
              value: ToolSortMode.personal,
              label: context.settingsText('סדר אישי'),
              subtitle: _isExtensions
                  ? context.settingsText('מאפשר גרירה והזזה של התוספים')
                  : context.settingsText('מאפשר גרירה והזזה של הכלים'),
            ),
            AppMenuEntry(
              value: ToolSortMode.alphabetical,
              label: context.settingsText('א–ב'),
            ),
          ],
          onSelected: _onSortModeChanged,
          onMenuClosed: _isTouchPlatform
              ? null
              : () {
                  if (mounted) _searchFocusNode.requestFocus();
                },
        ),
        if (!_isExtensions) ...[
          const SizedBox(width: AppTokens.spaceXS),
          AppIconButton(
            size: AppIconButtonSize.medium,
            icon: const Icon(FluentIcons.folder_add_24_regular),
            tooltip: context.settingsText(
              'קבוצה חדשה ב{section}',
              args: {'section': context.settingsText(kBuiltInToolsGroupLabel)},
            ),
            onPressed: _activeGroupId == null && _normalizedQuery.isEmpty
                ? _newGroupAction(PluginGroupSection.tools)
                : null,
          ),
        ],
        if (_isExtensions &&
            (widget.showDevTools ?? PluginDevToolsMode.enabled)) ...[
          const SizedBox(width: AppTokens.spaceXS),
          SquareIconButton.field(
            icon: FluentIcons.arrow_sync_24_regular,
            tooltip: context.settingsText('רענן תוספים'),
            onPressed: () =>
                context.read<PluginSystemBloc>().add(RefreshPlugins()),
          ),
        ],
      ],
    );
  }

  VoidCallback? _newGroupAction(PluginGroupSection section) => _groupsLoaded
      ? () => unawaited(
          _runGuarded(() => showPluginGroupEditor(context, section: section)),
        )
      : null;

  void _applySortMode(ToolSortMode mode) {
    if (!mounted || mode == _sortMode) return;
    setState(() {
      _sortMode = mode;
      _sortModeRevision++;
      _highlightedIndex = _normalizedQuery.isEmpty ? -1 : 0;
      _movedToolId = null;
    });
    _onDragEnded();
  }

  Future<void> _onSortModeChanged(ToolSortMode mode) async {
    if (!mounted || mode == _sortMode) return;
    _applySortMode(mode);
    _resetGridFocus();
    try {
      await saveToolSortMode(mode);
    } catch (error, stackTrace) {
      developer.log(
        'שמירת מיון הכלים נכשלה',
        name: 'otzaria.tools',
        error: error,
        stackTrace: stackTrace,
      );
      _applySortMode(loadToolSortMode());
    }
  }

  void _onQueryChanged(String value) {
    setState(() {
      _normalizedQuery = normalizeToolSearchText(value);
      if (_normalizedQuery.isNotEmpty) _activeGroupId = null;
      // בחיפוש התוצאה הראשונה מסומנת (Enter יפתח אותה); בלי חיפוש אין סימון.
      _highlightedIndex = _normalizedQuery.isEmpty ? -1 : 0;
    });
    if (_highlightedIndex >= 0) {
      WidgetsBinding.instance.addPostFrameCallback(_revealHighlightedTile);
    }
  }

  Widget _buildEmptyState(bool isOfflineMode, {bool scrollable = true}) {
    final activeGroup = _groupsById[_activeGroupId];
    if (activeGroup != null) {
      return OtzariaEmptyState(
        icon: FluentIcons.folder_24_regular,
        title: context.settingsText('הקבוצה ריקה'),
        message: context.settingsText(
          'גוררים לכאן פריט מהרשימה הראשית, או מוסיפים בעריכה',
        ),
        action: ActionButton.neutral(
          text: context.settingsText('הוספת פריטים'),
          onPressed: _groupsLoaded
              ? () => unawaited(
                  _runGuarded(
                    () => showPluginGroupEditor(context, group: activeGroup),
                  ),
                )
              : null,
        ),
      );
    }
    final hasQuery = _searchController.text.trim().isNotEmpty;
    final message = switch ((hasQuery, _isExtensions)) {
      (true, false) => context.settingsText('לא נמצאו כלים התואמים לחיפוש'),
      (true, true) => context.settingsText('לא נמצאו תוספים התואמים לחיפוש'),
      (false, false) => context.settingsText('לא נמצאו כלים זמינים'),
      (false, true) =>
        isOfflineMode
            ? context.settingsText('אין תוספים זמינים במצב מנותק')
            : context.settingsText('לא הותקנו תוספים'),
    };
    return OtzariaEmptyState(
      scrollable: scrollable,
      icon: hasQuery
          ? OtzariaIcons.search_not_found_24_regular
          : _isExtensions
          ? FluentIcons.puzzle_piece_24_regular
          : FluentIcons.toolbox_24_regular,
      title: message,
      message: hasQuery ? context.settingsText('נסה לחפש מילים אחרות') : null,
    );
  }

  /// בזמן גרירה מתוך הקבוצה כל השורה היא יעד שמוציא את הפריט מהקבוצה.
  Widget _buildGroupNavigation(PluginGroup group, int count) {
    return DragTarget<ToolCatalogEntry>(
      onWillAcceptWithDetails: (details) => _canDropOutOfGroup(details.data),
      onAcceptWithDetails: (details) => _dropOutOfGroup(details.data),
      builder: (context, candidates, _) {
        final theme = Theme.of(context);
        final cs = theme.colorScheme;
        final dragged = _draggingEntry;
        final dragging = dragged != null && _canDropOutOfGroup(dragged);
        final hovering = dragging && candidates.isNotEmpty;
        return Semantics(
          label: dragging ? context.settingsText('הוצאה מהקבוצה') : null,
          child: DecoratedBox(
            key: kGroupLeaveDropTargetKey,
            decoration: BoxDecoration(
              color: hovering
                  ? AppSurfaces.hoverRow(cs)
                  : (dragging ? AppSurfaces.dragTargetHighlight(cs) : null),
              borderRadius: AppTokens.borderRadiusAll,
              border: hovering
                  ? Border.all(
                      color: cs.primary,
                      width: AppTokens.focusRingWidth,
                    )
                  : null,
            ),
            child: Row(
              children: [
                AppIconButton(
                  icon: Icon(
                    dragging
                        ? FluentIcons.folder_arrow_up_24_regular
                        : FluentIcons.arrow_left_24_regular,
                  ),
                  tooltip: _isExtensions
                      ? context.settingsText('חזרה לכל התוספים')
                      : context.settingsText('חזרה לכל הכלים'),
                  onPressed: _leaveGroup,
                ),
                const SizedBox(width: AppTokens.spaceXS),
                Expanded(
                  child: dragging
                      ? Text(
                          context.settingsText('גרור לכאן כדי להוציא מהקבוצה'),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: cs.onSurfaceVariant,
                          ),
                        )
                      : Semantics(
                          header: true,
                          child: Text(
                            group.name,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.titleSmall,
                          ),
                        ),
                ),
                MetaChip(
                  label: count.toString(),
                  size: MetaChipSize.small,
                  tooltip: context.settingsText(
                    '{count} פריטים',
                    args: {'count': count},
                  ),
                ),
                AppIconButton(
                  icon: const Icon(FluentIcons.edit_24_regular),
                  tooltip: context.settingsText('עריכת קבוצה'),
                  onPressed: _groupsLoaded
                      ? () => unawaited(
                          _runGuarded(
                            () => showPluginGroupEditor(context, group: group),
                          ),
                        )
                      : null,
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildGrid(
    List<ToolCatalogEntry> entries,
    Set<String> openToolIds, {
    required _GridLayout layout,
    Widget? footer,
  }) {
    final columns = layout.columns;
    _keyboardColumns = columns;
    return Focus(
      autofocus: false,
      onKeyEvent: (_, event) => _handleKey(event, entries, columns),
      // היעד מאחורי הרשת כולה: קולט שחרור בשטח הריק שמתחת לקוביות, ומזין
      // את גלילת הקצה בכל מקום שאין בו קובייה קולטת.
      child: DragTarget<ToolCatalogEntry>(
        key: _gridAreaKey,
        // Flutter בודק קבלה בכניסה ליעד. המעבר מרווח לתא ריק נבדק בזמן התנועה.
        onWillAcceptWithDetails: (details) =>
            _endOfGroupTarget(details.data) != null,
        onMove: _moveOverGrid,
        onLeave: (_) => _onDragEnded(),
        onAcceptWithDetails: _dropAtEndOfGroup,
        // הרשת שומרת לפס רצועה קבועה משלה (kToolGridScrollbarGutter).
        builder: (context, _, _) => ScrollConfiguration(
          behavior: const EdgeScrollbarBehavior.right(reserveGutter: false),
          child: ScrollEdgeShadow(
            child: CustomScrollView(
              controller: _gridScrollController,
              slivers: _buildGridSlivers(
                groups: groupToolEntries(entries),
                layout: layout,
                openToolIds: openToolIds,
                footer: footer,
              ),
            ),
          ),
        ),
      ),
    );
  }

  List<Widget> _buildGridSlivers({
    required List<ToolGroup> groups,
    required _GridLayout layout,
    required Set<String> openToolIds,
    Widget? footer,
  }) {
    final theme = Theme.of(context);
    final rowExtent = layout.rowExtent;
    final slivers = <Widget>[
      if (_isExtensions)
        SliverPadding(
          padding: _scrollbarGutterPadding(bottom: AppTokens.spaceSM),
          sliver: const SliverToBoxAdapter(
            child: _IndependentPluginsNotice(),
          ),
        ),
    ];
    var runningIndex = 0;
    for (var i = 0; i < groups.length; i++) {
      final group = groups[i];
      final isNewLabel = i == 0 || group.label != groups[i - 1].label;
      if (i > 0 && isNewLabel) {
        slivers.add(
          const SliverPadding(
            // ui-lint: allow UIL-021 — המרווח בימין הפיזי בכוונה, מול פס הגלילה שמוצמד לימין (EdgeScrollbarBehavior.right, q10 Q16 A)
            padding: EdgeInsets.only(
              top: AppTokens.spaceMD,
              right: kToolGridScrollbarGutter,
              bottom: AppTokens.spaceSM,
            ),
            sliver: SliverToBoxAdapter(child: Divider(height: 1)),
          ),
        );
      }
      // ב"כלים" יש קבוצה אחת, ושמה כבר בכותרת החלונית.
      if (isNewLabel && _isExtensions) {
        slivers.add(
          SliverPadding(
            // ui-lint: allow UIL-021 — המרווח בימין הפיזי בכוונה, מול פס הגלילה שמוצמד לימין (EdgeScrollbarBehavior.right, q10 Q16 A)
            padding: const EdgeInsets.only(
              top: AppTokens.spaceSM,
              right: kToolGridScrollbarGutter,
              bottom: AppTokens.spaceSM,
            ),
            sliver: SliverToBoxAdapter(
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      context.settingsText(group.label),
                      style: theme.textTheme.titleSmall?.copyWith(
                        color: theme.colorScheme.secondary,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                  if (_activeGroupId == null && _normalizedQuery.isEmpty)
                    AppIconButton(
                      size: AppIconButtonSize.small,
                      icon: const Icon(FluentIcons.folder_add_20_regular),
                      tooltip: context.settingsText(
                        'קבוצה חדשה ב{section}',
                        args: {
                          'section': context.settingsText(kPluginsGroupLabel),
                        },
                      ),
                      onPressed: _newGroupAction(PluginGroupSection.plugins),
                    ),
                ],
              ),
            ),
          ),
        );
      }
      final groupStartIndex = runningIndex;
      runningIndex += group.entries.length;
      final reorderable = _isReorderEnabled
          ? group.entries
                .where(
                  (entry) =>
                      entry is! PluginGroupCatalogEntry ||
                      entry.members.isNotEmpty,
                )
                .toList()
          : const <ToolCatalogEntry>[];
      final reorderIndices = {
        for (var index = 0; index < reorderable.length; index++)
          reorderable[index].toolId: index,
      };
      if (i == _gridSectionKeys.length) _gridSectionKeys.add(GlobalKey());
      slivers.add(
        SliverPadding(
          // ui-lint: allow UIL-021 — המרווח בימין הפיזי בכוונה, מול פס הגלילה שמוצמד לימין (EdgeScrollbarBehavior.right, q10 Q16 A)
          padding: EdgeInsets.only(right: layout.gutter),
          sliver: SliverGrid(
            key: _gridSectionKeys[i],
            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: layout.columns,
              mainAxisSpacing: AppTokens.spaceSM,
              crossAxisSpacing: AppTokens.spaceSM,
              childAspectRatio: 1.0,
              mainAxisExtent: rowExtent,
            ),
            delegate: SliverChildBuilderDelegate(
              (context, index) => _buildTile(
                group: group.entries,
                reorderable: reorderable,
                reorderIndex: reorderIndices[group.entries[index].toolId] ?? -1,
                indexInGroup: index,
                flatIndex: groupStartIndex + index,
                layout: layout,
                openToolIds: openToolIds,
              ),
              childCount: group.entries.length,
            ),
          ),
        ),
      );
    }
    slivers.add(
      SliverPadding(
        // ui-lint: allow UIL-021 — המרווח בימין הפיזי בכוונה, מול פס הגלילה שמוצמד לימין (EdgeScrollbarBehavior.right, q10 Q16 A)
        padding: EdgeInsets.only(
          right: layout.gutter,
          bottom: _gridBottomInset,
        ),
        sliver: SliverToBoxAdapter(
          child: Column(
            children: [
              SizedBox(key: _gridEndKey, width: double.infinity, height: 0),
              if (footer != null) ...[
                const SizedBox(height: AppTokens.spaceMD),
                footer,
              ],
            ],
          ),
        ),
      ),
    );
    return slivers;
  }

  Widget _buildTile({
    required List<ToolCatalogEntry> group,
    required List<ToolCatalogEntry> reorderable,
    required int reorderIndex,
    required int indexInGroup,
    required int flatIndex,
    required _GridLayout layout,
    required Set<String> openToolIds,
  }) {
    final entry = group[indexInGroup];
    final canReorder = _isReorderEnabled && reorderIndex >= 0;
    final isFirst = reorderIndex == 0;
    final isLast = reorderIndex == reorderable.length - 1;
    VoidCallback? moveTo(
      int targetIndex, {
      required bool enabled,
      required bool placeAfter,
    }) => enabled
        ? () => _reorder(
            source: entry,
            target: reorderable[targetIndex],
            placeAfter: placeAfter,
          )
        : null;

    return _ReorderableToolTile(
      key: ValueKey(entry.toolId),
      entry: entry,
      canDrag: canReorder,
      showEndIndicator: entry.toolId == _endDropIndicatorId,
      onDragOver: _updateDragAutoScroll,
      onDragEnded: _onDragEnded,
      onAcceptSource: (source, {required placeAfter}) =>
          _reorder(source: source, target: entry, placeAfter: placeAfter),
      onGroupSource:
          _isReorderEnabled && _groupsLoaded && _activeGroupId == null
          ? (source) => _groupDrop(source, entry)
          : null,
      onDragStarted: () => _onTileDragStarted(entry),
      onDragFinished: _onTileDragFinished,
      tile: ToolTile(
        entry: entry,
        isOpen: entry is PluginGroupCatalogEntry
            ? entry.members.any((member) => openToolIds.contains(member.toolId))
            : openToolIds.contains(entry.toolId),
        isHighlighted: flatIndex == _highlightedIndex,
        gridWidth: layout.gridWidth,
        tileExtent: layout.rowExtent,
        movePulse: entry.toolId == _movedToolId ? _moveNonce : 0,
        // בלי זה הפוקוס נשאר על מסלול התפריט שנסגר, ומקשי הפאנל (Escape,
        // חצים, Enter) מפסיקים לעבוד עד לחיצה על שדה החיפוש.
        onMenuClosed: _isTouchPlatform
            ? null
            : () => _searchFocusNode.requestFocus(),
        actions: _tileActions(
          entry,
          onMoveEarlier: moveTo(
            reorderIndex - 1,
            enabled: canReorder && !isFirst,
            placeAfter: false,
          ),
          onMoveLater: moveTo(
            reorderIndex + 1,
            enabled: canReorder && !isLast,
            placeAfter: true,
          ),
          onMoveToStart: moveTo(
            0,
            enabled: canReorder && !isFirst,
            placeAfter: false,
          ),
          onMoveToEnd: moveTo(
            reorderable.length - 1,
            enabled: canReorder && !isLast,
            placeAfter: true,
          ),
        ),
        onTap: () => _activateEntry(entry),
      ),
    );
  }
}

/// כמה תוספים המוצגים בכלים נעלמו מהמשגר בגלל מצב מנותק.
int hiddenOfflinePluginCount(PluginSystemState pluginState) {
  if (pluginState is! PluginSystemLoaded) return 0;
  return pluginState.plugins
      .where((p) => p.enabled && p.showInTools && p.blockedInOfflineMode)
      .length;
}

/// כתובת חנות התוספים המלאה.
const String kPluginStoreUrl =
    '${PluginUpdateCheckService.storeBaseUrl}/plugins';

/// מרווח מול פס הגלילה של הרשת, לתוכן שמתחת לקוביות ומעליהן.
EdgeInsets _scrollbarGutterPadding({double top = 0, double bottom = 0}) =>
    // ui-lint: allow UIL-021 — המרווח בימין הפיזי בכוונה, מול פס הגלילה שמוצמד לימין (EdgeScrollbarBehavior.right, q10 Q16 A)
    EdgeInsets.only(
      top: top,
      right: kToolGridScrollbarGutter,
      bottom: bottom,
    );

/// הבהרה קבועה בראש מסך ההרחבות: גם תוסף מאושר אינו חלק מאוצריא.
class _IndependentPluginsNotice extends StatelessWidget {
  const _IndependentPluginsNotice();

  @override
  Widget build(BuildContext context) {
    return DefaultTextStyle.merge(
      textAlign: TextAlign.justify,
      child: AppInfoBanner(
        tone: AppInfoBannerTone.warning,
        title: context.settingsText('תוספים אלה אינם חלק מאוצריא'),
        message: context.settingsText(
          'הם פותחו בידי מפתחים עצמאיים, והאחריות עליהם מוטלת על מפתחיהם. התקנת תוספים רבים עלולה לפגוע בנוחות השימוש — התקן רק את מה שאתה צריך.',
        ),
      ),
    );
  }
}

/// שולי הרשימה: קישור לחנות תמיד, ובמצב מנותק — כמה תוספים הוסתרו.
class _PluginsFooter extends StatelessWidget {
  final int hiddenOfflineCount;

  const _PluginsFooter({required this.hiddenOfflineCount});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: _scrollbarGutterPadding(top: AppTokens.spaceMD),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (hiddenOfflineCount > 0)
            Padding(
              padding: const EdgeInsets.only(bottom: AppTokens.spaceSM),
              child: AppInfoBanner(
                icon: FluentIcons.wifi_off_24_regular,
                message: context.settingsText(
                  '{count} תוספים הדורשים רשת מוסתרים במצב מנותק',
                  args: {'count': hiddenOfflineCount},
                ),
              ),
            ),
          Align(
            child: ActionButton.inline(
              text: context.settingsText('לחנות התוספים'),
              onPressed: () => launchExternalUrl(
                Uri.parse(kPluginStoreUrl),
                mode: LaunchMode.externalApplication,
                context: context,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// סרגל צף לפעולות התוספים, בתחתית תחילת החלונית. ההתקנה היא כפתור אייקון
/// מלא (+ עם tooltip), כדי שלא יימוג מול רקע החלונית; כלי הפיתוח לידו
/// ככפתורי אייקון רגילים באותו גודל.
class _PluginsToolbar extends StatelessWidget {
  final bool showDevTools;
  final VoidCallback onInstall;
  final VoidCallback onLoadFolder;
  final VoidCallback onLoadLocalhost;

  const _PluginsToolbar({
    required this.showDevTools,
    required this.onInstall,
    required this.onLoadFolder,
    required this.onLoadLocalhost,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Material(
      color: cs.surfaceContainerHigh,
      shape: AppTokens.roundedShape,
      elevation: AppTokens.elevation2,
      shadowColor: AppShadows.color(cs),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.all(AppTokens.spaceXS),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Builder(
              builder: (context) {
                final side = AppIconButtonSize.medium.extent(
                  compact: AppDensity.of(context).isCompact,
                );
                return IconButton.filled(
                  icon: const Icon(FluentIcons.add_24_regular),
                  tooltip: context.settingsText('התקן תוסף חדש'),
                  onPressed: onInstall,
                  iconSize: AppIconButtonSize.medium.iconSize,
                  padding: EdgeInsets.zero,
                  constraints: BoxConstraints.tightFor(
                    width: side,
                    height: side,
                  ),
                  style: IconButton.styleFrom(
                    shape: const RoundedRectangleBorder(
                      borderRadius: AppTokens.borderRadiusAll,
                    ),
                    visualDensity: VisualDensity.standard,
                  ),
                );
              },
            ),
            if (showDevTools) ...[
              const SizedBox(width: AppTokens.spaceXS),
              AppIconButton(
                size: AppIconButtonSize.medium,
                icon: const Icon(FluentIcons.folder_add_24_regular),
                tooltip: context.settingsText('טען תיקיית תוסף'),
                onPressed: onLoadFolder,
              ),
              AppIconButton(
                size: AppIconButtonSize.medium,
                icon: const Icon(FluentIcons.globe_add_24_regular),
                tooltip: context.settingsText('טען תוסף מ-localhost'),
                onPressed: onLoadLocalhost,
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// עוטף קובייה ביכולת גרירה לסידור מחדש: גוררים קובייה, וקו ההוספה מראה בין
/// אילו קוביות היא תיפול — לפי חצי הקובייה שהסמן נמצא בו, כמו סידור לשוניות
/// בדפדפן. במגע הגרירה מתחילה בלחיצה ארוכה, כדי לא לחטוף את הגלילה.
class _ReorderableToolTile extends StatefulWidget {
  final ToolCatalogEntry entry;
  final ToolTile tile;
  final bool canDrag;

  /// קו "אחרי" כפוי — כשגרירה מרחפת בשטח הריק והקובייה היא סוף קבוצת היעד.
  final bool showEndIndicator;
  final void Function(ToolCatalogEntry source, {required bool placeAfter})
  onAcceptSource;
  final ValueChanged<ToolCatalogEntry>? onGroupSource;

  /// תזוזת גרירה מעל הקובייה — מזינה את גלילת הקצה של הרשת.
  final ValueChanged<Offset> onDragOver;

  /// הגרירה עזבה את הקובייה או הסתיימה — עוצרת את גלילת הקצה.
  final VoidCallback onDragEnded;

  /// גרירת הקובייה הזאת עצמה התחילה או הסתיימה.
  final VoidCallback onDragStarted;
  final VoidCallback onDragFinished;

  const _ReorderableToolTile({
    super.key,
    required this.entry,
    required this.tile,
    required this.canDrag,
    required this.showEndIndicator,
    required this.onDragOver,
    required this.onDragEnded,
    required this.onDragStarted,
    required this.onDragFinished,
    required this.onAcceptSource,
    this.onGroupSource,
  });

  @override
  State<_ReorderableToolTile> createState() => _ReorderableToolTileState();
}

class _ReorderableToolTileState extends State<_ReorderableToolTile> {
  /// `true` = הקובייה הנגררת תיפול *אחרי* הקובייה הזאת בסדר.
  bool _placeAfter = false;
  bool _groupDrop = false;

  bool _canReorder(ToolCatalogEntry source) =>
      widget.canDrag && canReorderBetween(source, widget.entry);

  bool _canGroup(ToolCatalogEntry source) =>
      widget.onGroupSource != null && canGroupBetween(source, widget.entry);

  /// בכיוון RTL "לפני" הוא הצד הימני של הקובייה, ולכן סמן בחצי הימני מציב
  /// לפניה וסמן בחצי השמאלי מציב אחריה.
  void _updateSide(ToolCatalogEntry source, Offset globalPointer) {
    // Flutter מדווח על תזוזה גם ליעדים שנדחו, כולל הקובייה הנגררת עצמה.
    if (!_canReorder(source) && !_canGroup(source)) return;
    final box = context.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return;
    final local = box.globalToLocal(globalPointer);
    final isRtl = Directionality.of(context) == TextDirection.rtl;
    final inLeadingHalf = local.dx < box.size.width / 2;
    final placeAfter = isRtl ? inLeadingHalf : !inLeadingHalf;
    final groupDrop =
        _canGroup(source) &&
        local.dx > box.size.width * 0.3 &&
        local.dx < box.size.width * 0.7 &&
        local.dy > box.size.height * 0.2 &&
        local.dy < box.size.height * 0.8;
    if (placeAfter != _placeAfter || groupDrop != _groupDrop) {
      setState(() {
        _placeAfter = placeAfter;
        _groupDrop = groupDrop;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return DragTarget<ToolCatalogEntry>(
      onWillAcceptWithDetails: (details) {
        _updateSide(details.data, details.offset);
        return _canReorder(details.data) || _canGroup(details.data);
      },
      onMove: (details) {
        _updateSide(details.data, details.offset);
        widget.onDragOver(details.offset);
      },
      onLeave: (_) {
        if (_groupDrop) setState(() => _groupDrop = false);
        widget.onDragEnded();
      },
      onAcceptWithDetails: (details) {
        if (_groupDrop && _canGroup(details.data)) {
          widget.onGroupSource!(details.data);
        } else if (_canReorder(details.data)) {
          widget.onAcceptSource(details.data, placeAfter: _placeAfter);
        }
      },
      builder: (context, candidates, _) {
        final source = candidates.firstOrNull;
        final grouping = source != null && _groupDrop;
        final tile = _DropInsertionIndicator(
          placeAfter: widget.showEndIndicator
              ? true
              : (source == null || grouping || !_canReorder(source)
                    ? null
                    : _placeAfter),
          child: grouping
              ? _PluginGroupDropIndicator(
                  intoExistingGroup: widget.entry is PluginGroupCatalogEntry,
                  child: widget.tile,
                )
              : widget.tile,
        );
        if (!widget.canDrag) return tile;

        final feedback = _ToolDragFeedback(entry: widget.entry);
        final placeholder = Opacity(opacity: 0.35, child: widget.tile);
        void onDragEnd(DraggableDetails _) {
          widget.onDragEnded();
          widget.onDragFinished();
        }

        return _isTouchPlatform
            ? LongPressDraggable<ToolCatalogEntry>(
                data: widget.entry,
                dragAnchorStrategy: pointerDragAnchorStrategy,
                feedback: feedback,
                childWhenDragging: placeholder,
                onDragStarted: widget.onDragStarted,
                onDragEnd: onDragEnd,
                child: tile,
              )
            : _SlopDraggable<ToolCatalogEntry>(
                data: widget.entry,
                dragAnchorStrategy: pointerDragAnchorStrategy,
                feedback: feedback,
                childWhenDragging: placeholder,
                onDragStarted: widget.onDragStarted,
                onDragEnd: onDragEnd,
                child: tile,
              );
      },
    );
  }
}

/// מרחק התזוזה שממנו לחיצה נחשבת גרירה.
///
/// ה-`Draggable` הרגיל תופס את המחווה כבר בפיקסל אחד בעכבר, ואז לחיצה שבה
/// היד רעדה קלות אינה מגיעה ללחצן שבקובייה — הכלי לא נפתח והתפריט לא נפתח.
const double _kToolDragSlop = 12;

/// עומק אזור הקצה שגרירה בתוכו גוללת את הרשת, כמו ברצועת הכרטיסיות.
const double _kGridAutoScrollEdge = 40;

/// קצב גלילת הקצה — פיקסלים לכל פעימה (פעימה לכל פריים בקירוב).
const double _kGridAutoScrollStep = 8;

const Duration _kGridAutoScrollTick = Duration(milliseconds: 16);

/// מזהה גרירה מיידי עם סף תזוזה גדול מברירת המחדל. תומך במצביע מדויק בלבד:
/// במגע הגרירה מתחילה בלחיצה ארוכה, כדי לא לחטוף את הגלילה.
class _SlopMultiDragGestureRecognizer extends MultiDragGestureRecognizer {
  _SlopMultiDragGestureRecognizer({super.debugOwner})
    : super(
        supportedDevices: const {
          PointerDeviceKind.mouse,
          PointerDeviceKind.trackpad,
          PointerDeviceKind.stylus,
          PointerDeviceKind.invertedStylus,
        },
      );

  @override
  MultiDragPointerState createNewPointerState(PointerDownEvent event) =>
      _SlopPointerState(event.position, event.kind, gestureSettings);

  @override
  String get debugDescription => 'tool tile drag';
}

class _SlopPointerState extends MultiDragPointerState {
  _SlopPointerState(super.initialPosition, super.kind, super.gestureSettings);

  @override
  void checkForResolutionAfterMove() {
    if ((pendingDelta?.distance ?? 0) > _kToolDragSlop) {
      resolve(GestureDisposition.accepted);
    }
  }

  @override
  void accepted(GestureMultiDragStartCallback starter) =>
      starter(initialPosition);
}

class _SlopDraggable<T extends Object> extends Draggable<T> {
  const _SlopDraggable({
    required super.child,
    required super.feedback,
    super.data,
    super.dragAnchorStrategy,
    super.childWhenDragging,
    super.onDragStarted,
    super.onDragEnd,
  });

  @override
  MultiDragGestureRecognizer createRecognizer(
    GestureMultiDragStartCallback onStart,
  ) => _SlopMultiDragGestureRecognizer(debugOwner: this)..onStart = onStart;
}

/// מפתח קו ההוספה שמוצג בגרירה, בצד שאליו הקובייה תיפול.
@visibleForTesting
const Key kToolDropIndicatorKey = Key('tool-drop-indicator');

/// שורת הניווט בתוך קבוצה — יעד הגרירה שמוציא פריט מהקבוצה.
@visibleForTesting
const Key kGroupLeaveDropTargetKey = Key('group-leave-drop-target');

/// קו ההוספה בקצה הקובייה. [placeAfter] ריק = הגרירה אינה מעל הקובייה הזאת.
class _DropInsertionIndicator extends StatelessWidget {
  static const double lineWidth = 3;

  final bool? placeAfter;
  final Widget child;

  const _DropInsertionIndicator({
    required this.placeAfter,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    final side = placeAfter;
    if (side == null) return child;
    final cs = Theme.of(context).colorScheme;
    return Stack(
      clipBehavior: Clip.none,
      children: [
        child,
        PositionedDirectional(
          top: 2,
          bottom: 2,
          start: side ? null : 0,
          end: side ? 0 : null,
          child: Container(
            key: kToolDropIndicatorKey,
            width: lineWidth,
            decoration: BoxDecoration(
              color: cs.primary,
              borderRadius: BorderRadius.circular(lineWidth),
            ),
          ),
        ),
      ],
    );
  }
}

class _PluginGroupDropIndicator extends StatelessWidget {
  final bool intoExistingGroup;
  final Widget child;

  const _PluginGroupDropIndicator({
    required this.intoExistingGroup,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Stack(
      fit: StackFit.expand,
      children: [
        child,
        IgnorePointer(
          child: DecoratedBox(
            key: const Key('plugin-group-drop-indicator'),
            decoration: BoxDecoration(
              color: AppSurfaces.hoverRow(cs),
              borderRadius: AppTokens.borderRadiusAll,
              border: Border.all(
                color: cs.primary,
                width: AppTokens.focusRingWidth,
              ),
            ),
            // סמל במקום תווית: קובייה ברוחב 88 חותכת כל טקסט.
            child: Center(
              child: Semantics(
                label: intoExistingGroup
                    ? context.settingsText('שחרר כדי להוסיף לקבוצה')
                    : context.settingsText('שחרר כדי לקבץ'),
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: cs.primary,
                    borderRadius: AppTokens.borderRadiusAll,
                  ),
                  child: Padding(
                    padding: const EdgeInsets.all(AppTokens.spaceXS),
                    child: Icon(
                      intoExistingGroup
                          ? FluentIcons.folder_arrow_right_24_regular
                          : FluentIcons.folder_add_24_regular,
                      size: AppTokens.iconMD,
                      color: cs.onPrimary,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// מה שצף מתחת לסמן בזמן גרירת קובייה.
class _ToolDragFeedback extends StatelessWidget {
  final ToolCatalogEntry entry;

  const _ToolDragFeedback({required this.entry});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Material(
      color: Colors.transparent,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(
          color: cs.surfaceContainerHighest,
          borderRadius: AppTokens.borderRadiusAll,
          boxShadow: AppShadows.floating(cs),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            entry.imageIcon != null
                ? ImageIcon(
                    AssetImage(entry.imageIcon!),
                    size: AppTokens.iconSM,
                  )
                : Icon(entry.icon, size: AppTokens.iconSM),
            const SizedBox(width: 8),
            Text(
              entry is PluginGroupCatalogEntry
                  ? entry.label
                  : context.settingsText(entry.label),
              style: const TextStyle(fontWeight: FontWeight.w500),
            ),
          ],
        ),
      ),
    );
  }
}

/// קובייה בודדת ברשת הכלים.
class ToolTile extends StatelessWidget {
  static const double menuButtonSize = 24;
  static const double menuIconSize = 13;

  /// ריבוע הקבוצה גדול מאייקון רגיל, כדי שארבעת האייקונים שבו יהיו קריאים.
  /// זה הגודל בחלונית הרגילה; בחלונית רחבה הוא גדל באותו יחס כמו האייקון.
  static const double maxGroupIconSize = AppTokens.iconXL;

  final ToolCatalogEntry entry;
  final bool isOpen;
  final bool isHighlighted;
  final VoidCallback onTap;

  /// רוחב הרשת, שממנו נגזרות מידות האייקון והתווית. null = קובייה מחוץ לרשת.
  final double? gridWidth;

  /// גובה הקובייה כשהרשת קובעת אותו בעצמה, ולא לפי [gridWidth].
  final double? tileExtent;

  /// פעולות תפריט ⋯. ריק = הקובייה מוצגת בלי כפתור פעולות.
  final List<ToolTileAction> actions;

  /// מזהה פעימת ההזזה: כל שינוי מריץ אנימציית הדגשה קצרה. 0 = ללא פעימה.
  final int movePulse;

  /// נקרא כשתפריט הפעולות נסגר — הפאנל מחזיר לעצמו את הפוקוס למקלדת.
  final VoidCallback? onMenuClosed;

  const ToolTile({
    super.key,
    required this.entry,
    required this.isOpen,
    required this.isHighlighted,
    required this.onTap,
    this.gridWidth,
    this.tileExtent,
    this.actions = const [],
    this.movePulse = 0,
    this.onMenuClosed,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final folder = entry is PluginGroupCatalogEntry
        ? entry as PluginGroupCatalogEntry
        : null;
    final tile = _MovePulse(
      nonce: movePulse,
      child: Semantics(
        button: true,
        selected: isHighlighted,
        label: folder == null
            ? null
            : context.settingsText(
                'קבוצה {name}, {count} פריטים',
                args: {'name': folder.label, 'count': folder.members.length},
              ),
        hint: folder == null ? null : context.settingsText('פתיחה'),
        child: _MenuRevealScope(
          forceVisible: isHighlighted,
          builder: (context, menuVisible, setMenuOpen, menuKey) =>
              _buildSurface(
                context,
                child: Stack(
                  children: [
                    // האייקון והכותרת ממורכזים כגוש אחד.
                    // בקבוצה תווית ה-Semantics החיצונית כבר מקריאה את שמה.
                    ExcludeSemantics(
                      excluding: folder != null,
                      child: Center(
                        child: Padding(
                          padding: const EdgeInsets.all(AppTokens.spaceXS),
                          child: LayoutBuilder(
                            builder: (context, constraints) {
                              final gridWidth = this.gridWidth;
                              final ownExtent =
                                  constraints.maxHeight + AppTokens.spaceXS * 2;
                              final tileExtent = gridWidth == null
                                  ? ownExtent
                                  : this.tileExtent ??
                                        math.min(
                                          ownExtent,
                                          ToolTileMetrics.steadyTileExtentFor(
                                            gridWidth,
                                          ),
                                        );
                              final maxIconSize = gridWidth == null
                                  ? ToolTileMetrics.maxIconSize
                                  : ToolTileMetrics.maxIconSizeFor(gridWidth);
                              return Column(
                                mainAxisSize: MainAxisSize.min,
                                crossAxisAlignment: CrossAxisAlignment.center,
                                children: [
                                  _buildIcon(
                                    cs,
                                    theme.textTheme,
                                    ToolTileMetrics.tileIconSizeFor(
                                      tileExtent,
                                      max: folder != null
                                          ? maxGroupIconSize *
                                                maxIconSize /
                                                ToolTileMetrics.maxIconSize
                                          : maxIconSize,
                                      textTheme: theme.textTheme,
                                      textScaler: MediaQuery.textScalerOf(
                                        context,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(height: AppTokens.spaceXS),
                                  Flexible(
                                    child: Text(
                                      _toolLabel(
                                        entry,
                                        SettingsTextScope.languageOf(context),
                                      ),
                                      textAlign: TextAlign.center,
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                      style:
                                          ToolTileMetrics.labelStyleFor(
                                            theme.textTheme,
                                            tileExtent,
                                          ).copyWith(
                                            height:
                                                ToolTileMetrics.labelLineHeight,
                                            fontWeight: FontWeight.w600,
                                            color: cs.onSurface,
                                          ),
                                    ),
                                  ),
                                ],
                              );
                            },
                          ),
                        ),
                      ),
                    ),
                    if (actions.isNotEmpty)
                      PositionedDirectional(
                        top: 0,
                        end: 0,
                        child: _buildMenuButton(
                          context,
                          cs,
                          visible: menuVisible,
                          setMenuOpen: setMenuOpen,
                          menuKey: menuKey,
                        ),
                      ),
                    if (entry.isDevelopment)
                      PositionedDirectional(
                        bottom: 2,
                        start: 4,
                        child: const PluginDevBadge(),
                      ),
                    if (entry.trustMark != PluginTrustMark.none)
                      PositionedDirectional(
                        bottom: 0,
                        end: 0,
                        child: PluginTrustDot(mark: entry.trustMark),
                      ),
                    if (isOpen && folder == null)
                      PositionedDirectional(
                        top: 4,
                        start: 4,
                        child: Icon(
                          FluentIcons.checkmark_circle_16_filled,
                          size: 12,
                          color: cs.primary,
                        ),
                      ),
                  ],
                ),
              ),
        ),
      ),
    );

    final description = entry.plugin?.manifest.description.trim();
    if (description == null || description.isEmpty) return tile;
    return Tooltip(
      message: description,
      waitDuration: AppTokens.hoverPreviewDelay,
      triggerMode: TooltipTriggerMode.manual,
      ignorePointer: true,
      child: tile,
    );
  }

  Widget _buildSurface(BuildContext context, {required Widget child}) {
    final cs = Theme.of(context).colorScheme;
    return Material(
      color: isHighlighted ? AppSurfaces.selectedRow(cs) : Colors.transparent,
      surfaceTintColor: Colors.transparent,
      shape: isHighlighted
          ? AppCard.shape(
              cs,
              selectedBorder: AppSurfaces.selectedBorder(context),
            )
          : AppTokens.roundedShape,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        mouseCursor: SystemMouseCursors.click,
        hoverDuration: Durations.medium1,
        // בהיר מרקע החלונית, כמו כרטיס בסימניות; ברירת המחדל כהה אותו.
        hoverColor: AppSurfaces.card(context),
        child: child,
      ),
    );
  }

  Widget _buildMenuButton(
    BuildContext context,
    ColorScheme cs, {
    required bool visible,
    required ValueChanged<bool> setMenuOpen,
    required GlobalKey menuKey,
  }) {
    return AnimatedOpacity(
      opacity: visible ? 1 : 0,
      duration: AppMotion.duration(context, Durations.short3),
      child: SizedBox(
        width: menuButtonSize,
        height: menuButtonSize,
        child: AppPopupMenuButton<VoidCallback>(
          key: menuKey,
          tooltip: context.settingsText('אפשרויות נוספות'),
          icon: Icon(
            FluentIcons.more_vertical_24_regular,
            size: menuIconSize,
            color: cs.secondary,
          ),
          padding: EdgeInsets.zero,
          constraints: const BoxConstraints(
            minWidth: menuButtonSize,
            minHeight: menuButtonSize,
          ),
          onSelected: (action) => action(),
          onMenuOpened: () => setMenuOpen(true),
          onMenuClosed: () {
            setMenuOpen(false);
            onMenuClosed?.call();
          },
          itemBuilder: (context) {
            final metrics =
                Theme.of(context).extension<AppMenuMetrics>() ??
                AppMenuMetrics.create(compactMenus: false);
            return [
              for (final action in actions) ...[
                if (action.dividerBefore) const PopupMenuDivider(),
                _menuItem(context, metrics, action),
              ],
            ];
          },
        ),
      ),
    );
  }

  PopupMenuEntry<VoidCallback> _menuItem(
    BuildContext context,
    AppMenuMetrics metrics,
    ToolTileAction action,
  ) {
    final children = action.children;
    // תת-תפריט שכל פעולותיו מושבתות מרונדר כשורה מעומעמת רגילה: שורת תת-תפריט
    // נפתחת בלחיצה על ה-InkWell הפנימי שלה גם כשהפריט מושבת.
    if (children != null && children.any((child) => child.onTap != null)) {
      return buildAppSubmenuPopupMenuItem<VoidCallback>(
        context: context,
        metrics: metrics,
        label: context.settingsText(action.label),
        icon: action.icon,
        menuChildren: [
          for (final child in children) _menuItem(context, metrics, child),
        ],
        onSelected: (selected) => selected(),
      );
    }
    return buildAppPopupMenuItem<VoidCallback>(
      context,
      AppMenuEntry<VoidCallback>(
        value: action.onTap ?? () {},
        label: context.settingsText(action.label),
        icon: action.icon,
        enabled: action.onTap != null,
        isDestructive: action.isDestructive,
      ),
      metrics,
      null,
    );
  }

  /// קבוצה מזוהה בריבוע עם מסגרת דקה, כדי שלא תיבלע בערכה בהירה.
  Widget _buildIcon(ColorScheme cs, TextTheme textTheme, double iconSize) {
    final folder = entry;
    if (folder is PluginGroupCatalogEntry) {
      // מעל ארבעה חברים התא הרביעי מראה כמה עוד יש, כמו תיקייה בטלפון.
      final overflow = folder.members.length > 4;
      final members = folder.members.take(overflow ? 3 : 4).toList();
      final hidden = folder.members.length - 3;
      // האייקונים גדלים עם הריבוע, כדי שיהיו קריאים כמו אייקון רגיל.
      final inner = iconSize - 2 * (AppTokens.space2XS + AppTokens.borderThin);
      final cellSize = (inner - AppTokens.space2XS) / 2;
      Widget cell(int index) {
        if (overflow && index == 3) {
          return SizedBox.square(
            dimension: cellSize,
            child: Center(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  hidden > 99 ? '+99' : '+$hidden',
                  textDirection: TextDirection.ltr,
                  style: textTheme.labelSmall?.copyWith(
                    color: cs.onSurfaceVariant,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ),
          );
        }
        if (index >= members.length) {
          return SizedBox.square(dimension: cellSize);
        }
        final member = members[index];
        return member.imageIcon != null
            ? ImageIcon(
                AssetImage(member.imageIcon!),
                size: cellSize,
                color: cs.primary,
              )
            : Icon(member.icon, size: cellSize, color: cs.primary);
      }

      return SizedBox.square(
        dimension: iconSize,
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: cs.surfaceContainerHighest,
            borderRadius: AppTokens.borderRadiusAll,
            border: Border.all(
              color: cs.outlineVariant,
              width: AppTokens.borderThin,
            ),
          ),
          child: Padding(
            padding: const EdgeInsets.all(AppTokens.space2XS),
            child: Center(
              child: members.isEmpty
                  ? Icon(
                      FluentIcons.folder_24_regular,
                      size: inner * 0.6,
                      color: cs.onSurfaceVariant,
                    )
                  : Column(
                      mainAxisSize: MainAxisSize.min,
                      spacing: AppTokens.space2XS,
                      children: [
                        for (var row = 0; row < 2; row++)
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            spacing: AppTokens.space2XS,
                            children: [cell(row * 2), cell(row * 2 + 1)],
                          ),
                      ],
                    ),
            ),
          ),
        ),
      );
    }
    if (entry.imageIcon != null) {
      return ImageIcon(
        AssetImage(entry.imageIcon!),
        size: iconSize,
        color: cs.primary,
      );
    }
    return Icon(entry.icon, size: iconSize, color: cs.primary);
  }
}

/// מציג את כפתור הפעולות של קובייה רק כשיש בו צורך (#6409): כשהעכבר מעל
/// הקובייה, כשהפוקוס בתוכה, כשהתפריט שלה פתוח או כשהיא מסומנת במקלדת. בלי
/// עכבר מחובר (מגע) אין ריחוף, ולכן הכפתור מוצג תמיד.
class _MenuRevealScope extends StatefulWidget {
  final bool forceVisible;
  final Widget Function(
    BuildContext context,
    bool menuVisible,
    ValueChanged<bool> setMenuOpen,
    GlobalKey menuKey,
  )
  builder;

  const _MenuRevealScope({required this.forceVisible, required this.builder});

  @override
  State<_MenuRevealScope> createState() => _MenuRevealScopeState();
}

class _MenuRevealScopeState extends State<_MenuRevealScope> {
  final _mouseTracker = RendererBinding.instance.mouseTracker;
  final _menuKey = GlobalKey();
  bool _hovered = false;
  bool _focused = false;
  bool _menuOpen = false;

  @override
  void initState() {
    super.initState();
    _mouseTracker.addListener(_rebuild);
  }

  @override
  void dispose() {
    _mouseTracker.removeListener(_rebuild);
    super.dispose();
  }

  void _rebuild() {
    if (mounted) setState(() {});
  }

  void _setMenuOpen(bool value) {
    if (mounted) setState(() => _menuOpen = value);
  }

  @override
  Widget build(BuildContext context) {
    final visible =
        widget.forceVisible ||
        !_mouseTracker.mouseIsConnected ||
        _hovered ||
        _focused ||
        _menuOpen;
    return Focus(
      canRequestFocus: false,
      skipTraversal: true,
      onFocusChange: (value) => setState(() => _focused = value),
      child: MouseRegion(
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        // לחיצה ימנית פותחת את אותו תפריט ⋯, גם כשהכפתור מוסתר.
        child: GestureDetector(
          onSecondaryTap: () => (_menuKey.currentState as dynamic)?.showMenu(),
          child: widget.builder(context, visible, _setMenuOpen, _menuKey),
        ),
      ),
    );
  }
}

/// פעימת הדגשה קצרה על קובייה שזזה — מראה למשתמש לאן היא נחתה.
class _MovePulse extends StatefulWidget {
  final int nonce;
  final Widget child;

  const _MovePulse({required this.nonce, required this.child});

  @override
  State<_MovePulse> createState() => _MovePulseState();
}

class _MovePulseState extends State<_MovePulse>
    with SingleTickerProviderStateMixin {
  static const _pulseDuration = Duration(milliseconds: 320);

  late final AnimationController _controller = AnimationController(
    duration: AppMotion.controller(_pulseDuration),
    vsync: this,
    value: 1.0,
  );
  late final Animation<double> _progress = CurvedAnimation(
    parent: _controller,
    curve: Curves.easeOut,
  );

  @override
  void didUpdateWidget(covariant _MovePulse oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.nonce != oldWidget.nonce && widget.nonce != 0) {
      _controller.duration = AppMotion.controller(_pulseDuration);
      _controller.forward(from: 0);
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return AnimatedBuilder(
      animation: _progress,
      // מבנה העץ קבוע גם במנוחה: החלפת מבנה בתחילת הפעימה ובסופה הייתה בונה
      // את הקובייה מחדש ומאפסת את מצב הריחוף שלה.
      builder: (context, child) {
        final remaining = 1.0 - _progress.value;
        return Transform.scale(
          scale: 1.0 - 0.06 * remaining,
          child: DecoratedBox(
            decoration: BoxDecoration(
              borderRadius: AppTokens.borderRadiusAll,
              boxShadow: [
                BoxShadow(
                  color: cs.primary.withValues(alpha: 0.35 * remaining),
                  blurRadius: 12 * remaining,
                ),
              ],
            ),
            child: child,
          ),
        );
      },
      child: widget.child,
    );
  }
}
