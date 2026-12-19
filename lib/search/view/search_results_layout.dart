import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:otzaria/tabs/bloc/tabs_bloc.dart';
import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:otzaria/search/search_defaults.dart';
import 'package:otzaria/search/view/full_text_settings_widgets.dart';
import 'package:otzaria/settings/settings_exports.dart';
import 'package:otzaria/tabs/models/searching_tab.dart';
import 'package:otzaria/theme/app_density.dart';
import 'package:otzaria/theme/app_surfaces.dart';
import 'package:otzaria/theme/app_tokens.dart';
import 'package:otzaria/theme/layout_tokens.dart';
import 'package:otzaria/widgets/controls/bar_button.dart';
import 'package:otzaria/widgets/navigation/app_top_bar.dart';
import 'package:otzaria/widgets/navigation/nav_panel_search.dart';
import 'package:otzaria/widgets/layout/side_pane_specs.dart';
import 'package:otzaria/widgets/navigation/nav_side_panel.dart';
import 'package:otzaria/widgets/navigation/reader_nav_center.dart';
import 'package:otzaria/widgets/text/otzaria_search_field.dart';
import 'package:otzaria/theme/app_motion.dart';

/// רוחב הסרגל הזמין לבוררים, שמתחתיו הם מתכווצים לכפתורי אייקון.
/// פקדים נוספים מפחיתים את התקציב בלי לשנות את סף הבוררים הקיימים.
const double _kMenusCollapseWidth = 900;

const double _kQuerySecondRowBelow = 600;

/// האם חלונית התצוגה המקדימה של תוצאות החיפוש זמינה. הסף לפי רוחב המסך ולא
/// לפי אזור התוצאות, כמו בספרייה ([LayoutBreakpoints.compact]): בטלפון לחיצה
/// אחת על תוצאה ממשיכה לפתוח את הספר, ואזור תוצאות צר במסך רחב מציג את
/// התצוגה המקדימה (issue #6080).
bool searchPreviewAvailable(BuildContext context) =>
    MediaQuery.sizeOf(context).width >= LayoutBreakpoints.compact;

/// פריסת מסך תוצאות החיפוש, משותפת לחיפוש הרגיל ולחיפוש החכם: סרגל עליון
/// עם מילות החיפוש והמונים, חלונית הקטגוריות והתוצאות.
class SearchResultsLayout extends StatefulWidget {
  const SearchResultsLayout({
    super.key,
    required this.tab,
    required this.hasQuery,
    required this.onEditSearch,
    required this.countsBuilder,
    required this.results,
    required this.facetPane,
    this.onClosePreview,
    this.extraTrailingItems,
    this.additionalToolbarWidth = 0,
    this.header,
    this.banners = const [],
    this.label = 'חיפוש',
    this.query,
  });

  final SearchingTab tab;
  final bool hasQuery;
  final VoidCallback onEditSearch;
  final VoidCallback? onClosePreview;

  /// מוני התוצאות בסרגל; [collapsed] כשהסרגל צר.
  final Widget Function(BuildContext context, bool collapsed) countsBuilder;

  /// אזור התוצאות, כולל חלונית התצוגה המקדימה (צפה מעליו כשאין לה מקום;
  /// ראו [searchPreviewAvailable]).
  final Widget results;

  /// עץ הקטגוריות עם הספירות.
  final Widget facetPane;

  /// פקדים נוספים בסוף הסרגל, אחרי לחצן התצוגה המקדימה.
  final List<AppTopBarItem> Function(bool collapsed)? extraTrailingItems;

  /// רוחב פקדים נוספים וריווחם, שאינו פנוי לבוררי הסרגל.
  final double additionalToolbarWidth;

  /// מעל הסרגל (למשל אזהרת אינדוקס).
  final Widget? header;

  /// מתחת לסרגל, מעל התוצאות.
  final List<Widget> banners;

  /// התווית שלפני מילות החיפוש בפריסה הרחבה.
  final String label;

  /// השאילתה שבסרגל, כשאינה של ה-SearchBloc של הכרטיסייה.
  final String? query;

  /// מעבר מונפש בין ה-dropdown המלא לכפתור האייקון המכווץ.
  static Widget animatedBarControl({
    required bool collapsed,
    required Widget child,
  }) {
    return Builder(
      builder: (context) {
        final duration = AppMotion.duration(context, AppTokens.animNormal);
        return AnimatedSize(
          duration: duration,
          curve: Curves.easeInOut,
          child: AnimatedSwitcher(
            duration: duration,
            transitionBuilder: (child, animation) => FadeTransition(
              opacity: animation,
              child: ScaleTransition(scale: animation, child: child),
            ),
            child: KeyedSubtree(key: ValueKey(collapsed), child: child),
          ),
        );
      },
    );
  }

  @override
  State<SearchResultsLayout> createState() => _SearchResultsLayoutState();
}

class _SearchResultsLayoutState extends State<SearchResultsLayout> {
  // במסך צר עץ הקטגוריות תופס את כל הרוחב ומסתיר את התוצאות. לכן בכניסה
  // הראשונה לכל טאב במסך צר סוגרים את העץ אוטומטית.
  bool _appliedNarrowLeftPaneDefault = false;
  // רוחב חי של פאנל הסינון בזמן גרירה; נשמר להגדרות ב-onPaneResizeEnd.
  double? _facetPaneWidthOverride;

  /// פעולת החיפוש של חלונית הסינון — מוזנת לסרגל שבסרגל העליון.
  final NavPanelSearchHost _searchHost = NavPanelSearchHost();

  /// אזור התוצאות עובר בין הפריסה הצרה לרחבה בלי להיבנות מחדש: בלי המפתח
  /// מעבר ברוחב 800 מאבד את מצב הרשימה ואת הפוקוס, ו-Escape כבר לא מגיע
  /// לתצוגה המקדימה שנשארה פתוחה מעליה (issue #6080).
  final GlobalKey _resultsKey = GlobalKey();

  @override
  void dispose() {
    _searchHost.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        const narrowBelow = 800.0;
        final isNarrow = constraints.maxWidth < narrowBelow;
        if (isNarrow && !_appliedNarrowLeftPaneDefault) {
          _appliedNarrowLeftPaneDefault = true;
          if (widget.tab.isLeftPaneOpen.value) {
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (mounted) widget.tab.isLeftPaneOpen.value = false;
            });
          }
        }
        final collapseMenus =
            constraints.maxWidth - widget.additionalToolbarWidth <
            _kMenusCollapseWidth;
        if (isNarrow) {
          return _buildForSmallScreens(
            collapseMenus,
            separateActions: constraints.maxWidth < LayoutBreakpoints.compact,
            queryOnSecondRow: constraints.maxWidth < _kQuerySecondRowBelow,
          );
        }
        return _buildForWideScreens(constraints.maxWidth);
      },
    );
  }

  /// התוצאות הן אזור כלים: כרטיסים על רקע הלוח (DD-18). עץ הסינון שלצדן הוא
  /// חלונית ונשאר ברקע חלונית הניווט.
  BoxDecoration _resultsDecoration(BuildContext context) =>
      BoxDecoration(color: AppSurfaces.panelBackground(context));

  Widget _buildForSmallScreens(
    bool collapseMenus, {
    required bool separateActions,
    required bool queryOnSecondRow,
  }) {
    return Container(
      clipBehavior: Clip.hardEdge,
      decoration: const BoxDecoration(),
      child: Column(
        children: [
          ?widget.header,
          _buildSearchTopBar(
            collapseMenus: collapseMenus,
            separateActions: separateActions,
            queryOnSecondRow: queryOnSecondRow,
          ),
          ...widget.banners,
          Expanded(
            child: Stack(
              children: [
                Container(
                  clipBehavior: Clip.hardEdge,
                  decoration: _resultsDecoration(context),
                  child: KeyedSubtree(key: _resultsKey, child: widget.results),
                ),
                ValueListenableBuilder(
                  valueListenable: widget.tab.isLeftPaneOpen,
                  builder: (context, value, child) => ClipRect(
                    child: AnimatedSize(
                      duration: AppMotion.duration(
                        context,
                        AppTokens.animPanelSlide,
                      ),
                      child: Align(
                        alignment: AlignmentDirectional.centerStart,
                        widthFactor: value ? 1 : 0,
                        child: SizedBox(
                          width: 500,
                          child: ExcludeFocus(
                            excluding: !value,
                            child: Container(
                              color: NavSidePanel.background(context),
                              child: Column(
                                children: [
                                  _buildPaneHeader(withToggle: false),
                                  Expanded(child: _buildFacetPane()),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// טור הניווט וטור התוצאות זה לצד זה, לכל הגובה: הניווט מתייחס לתוצאות,
  /// ולכן כותרתו ("ניווט בתוצאות החיפוש") ולחצן הסגירה שבה עומדים בראשו,
  /// וסרגל החיפוש — מעל התוצאות בלבד. כשהחלונית סגורה, לחצן הפתיחה בסרגל.
  Widget _buildForWideScreens(double maxWidth) {
    return Column(
      children: [
        ?widget.header,
        Expanded(
          child: ValueListenableBuilder<bool>(
            valueListenable: widget.tab.isLeftPaneOpen,
            builder: (context, isOpen, _) {
              return BlocBuilder<SettingsBloc, SettingsState>(
                buildWhen: (p, c) =>
                    p.facetFilteringWidth != c.facetFilteringWidth,
                builder: (context, settingsState) {
                  final paneWidth =
                      (_facetPaneWidthOverride ??
                              settingsState.facetFilteringWidth)
                          .clamp(
                            SidePaneSpecs.searchFacets.minPaneWidth,
                            SidePaneSpecs.searchFacets.maxPaneWidth!,
                          );
                  // הסרגל ברוחב טור התוצאות בלבד.
                  final barWidth = maxWidth - (isOpen ? paneWidth : 0);
                  final collapseMenus =
                      barWidth - widget.additionalToolbarWidth <
                      _kMenusCollapseWidth;
                  return NavSidePanel(
                    isOpen: isOpen,
                    alignment: AlignmentDirectional.centerEnd,
                    mainContent: Column(
                      children: [
                        _buildSearchTopBar(
                          collapseMenus: collapseMenus,
                          isWideLayout: true,
                          showPaneToggle: !isOpen,
                        ),
                        ...widget.banners,
                        Expanded(
                          child: Container(
                            clipBehavior: Clip.hardEdge,
                            decoration: _resultsDecoration(context),
                            child: KeyedSubtree(
                              key: _resultsKey,
                              child: widget.results,
                            ),
                          ),
                        ),
                      ],
                    ),
                    paneContent: Column(
                      children: [
                        _buildPaneHeader(withToggle: isOpen),
                        Expanded(child: _buildFacetPane()),
                      ],
                    ),
                    paneWidth: paneWidth,
                    minMainContentWidth:
                        SidePaneSpecs.searchFacets.minMainContentWidth,
                    onClose: () => _setLeftPaneOpen(false),
                    isResizable: true,
                    minPaneWidth: SidePaneSpecs.searchFacets.minPaneWidth,
                    maxPaneWidth: SidePaneSpecs.searchFacets.maxPaneWidth,
                    autoHandleResponsiveVisibility: false,
                    onPaneWidthChanged: (w) => _facetPaneWidthOverride = w,
                    onPaneResizeEnd: () {
                      final w = _facetPaneWidthOverride;
                      if (w != null) {
                        context.read<SettingsBloc>().add(
                          UpdateFacetFilteringWidth(w),
                        );
                      }
                    },
                  );
                },
              );
            },
          ),
        ),
      ],
    );
  }

  /// כותרת טור הניווט, בגובה הסרגל שמעל התוצאות. בפריסה הרחבה בימינה לחצן
  /// הסגירה, רק כשהחלונית פתוחה: בזמן הסגירה היא עדיין בעץ, ולחצן שני היה
  /// נשאר שם בלי להיראות. בצרה הלחצן נשאר בסרגל, והחלונית צפה מתחתיו.
  Widget _buildPaneHeader({required bool withToggle}) {
    final isCompact = AppDensity.of(context).isCompact;
    final theme = Theme.of(context);
    final border = AppSurfaces.regionBorder(context);
    return Container(
      height: AppTopBar.barHeight(isCompact),
      padding: EdgeInsets.symmetric(
        horizontal: AppTopBar.horizontalPadding(isCompact),
      ),
      decoration: border == null
          ? null
          : BoxDecoration(
              border: Border(
                bottom: BorderSide(color: border, width: AppTokens.borderThin),
              ),
            ),
      child: Row(
        children: [
          if (withToggle) ...[
            NavPanelToggleButton(
              isOpen: true,
              onToggle: () => _setLeftPaneOpen(false),
            ),
            const SizedBox(width: AppTokens.spaceSM),
          ] else
            const SizedBox(width: AppTokens.spaceSM),
          Expanded(
            child: MediaQuery.withClampedTextScaling(
              maxScaleFactor: AppTopBar.maxTextScale,
              child: Text(
                'ניווט בתוצאות החיפוש',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.titleSmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildFacetPane() => NavPanelSearchScope(
    host: _searchHost,
    child: NavPanelSearchSlot(index: 0, child: widget.facetPane),
  );

  /// שינוי מצב עץ התוצאות ביוזמת המשתמש — נשמר גם כברירת מחדל גלובלית.
  /// סגירות אוטומטיות (מסך צר, הרצת חיפוש) אינן עוברות כאן בכוונה.
  void _setLeftPaneOpen(bool isOpen) {
    widget.tab.isLeftPaneOpen.value = isOpen;
    SearchDefaults.saveResultsTreeOpenDefault(isOpen);
    if (!isOpen) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted ||
          !widget.tab.isLeftPaneOpen.value ||
          !TickerMode.valuesOf(context).enabled ||
          ModalRoute.of(context)?.isCurrent == false ||
          !NavPanelSearch.isWide(context)) {
        return;
      }
      final activePane = context.read<TabsBloc?>()?.state.activePane;
      if (activePane != null && !identical(activePane, widget.tab)) return;
      _searchHost.openCollapsibleSearch(0);
    });
  }

  /// הסרגל העליון — זהה בכל רוחבי המסך.
  /// [collapseMenus] מכווץ את בוררי המיון והאיחוד לכפתורי אייקון.
  Widget _buildSearchTopBar({
    required bool collapseMenus,
    bool isWideLayout = false,
    bool separateActions = false,
    bool queryOnSecondRow = false,
    bool showPaneToggle = true,
  }) {
    final hasQuery = widget.hasQuery;
    final secondRowQuery = hasQuery && queryOnSecondRow;
    final actions = hasQuery
        ? widget.extraTrailingItems?.call(collapseMenus) ??
              const <AppTopBarItem>[]
        : const <AppTopBarItem>[];
    final spacing = AppTopBar.itemSpacing(AppDensity.of(context).isCompact);
    return AppTopBar(
      minCenterWidth: secondRowQuery ? 0.0 : ReaderNavCenter.minTitleWidth,
      leadingItems: [
        if (showPaneToggle)
          AppTopBarItem(
            widget: ValueListenableBuilder<bool>(
              valueListenable: widget.tab.isLeftPaneOpen,
              builder: (context, isOpen, _) => NavPanelToggleButton(
                isOpen: isOpen,
                onToggle: () => _setLeftPaneOpen(!isOpen),
              ),
            ),
          ),
      ],
      center: secondRowQuery
          ? null
          : hasQuery
          ? _buildQueryDisplay(showLabel: isWideLayout)
          : const SizedBox.shrink(),
      trailingItems: hasQuery
          ? [
              AppTopBarItem(
                // בלוק המונים מצטמצם עם ellipsis כשאין מקום לשאר הפקדים,
                // במקום לדחוף אותם אל מחוץ לסרגל.
                flexible: true,
                widget: widget.countsBuilder(context, collapseMenus),
              ),
              // לחצן העין קיים רק בפריסה הרחבה — שם יש חלונית תצוגה מקדימה.
              if (isWideLayout)
                AppTopBarItem(
                  dividerBefore: true,
                  widget: _buildPreviewToggleButton(),
                ),
              if (!separateActions) ...actions,
            ]
          : const [],
      // השורה הנפרדת מייתרת את המפריד מן המונים; Wrap מקצה רוחב לפקדים
      // בלי Flexible, ששייך רק לשורה הראשית.
      secondaryRow: secondRowQuery || (separateActions && actions.isNotEmpty)
          ? Column(
              children: [
                if (secondRowQuery) _buildQuerySecondRow(context),
                if (separateActions && actions.isNotEmpty)
                  Padding(
                    padding: EdgeInsets.symmetric(
                      horizontal: AppTopBar.horizontalPadding(
                        AppDensity.of(context).isCompact,
                      ),
                    ),
                    child: Wrap(
                      spacing: spacing,
                      runSpacing: spacing,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [for (final action in actions) action.widget],
                    ),
                  ),
              ],
            )
          : null,
    );
  }

  Widget _buildQuerySecondRow(BuildContext context) => Padding(
    padding: EdgeInsets.symmetric(
      horizontal: AppTopBar.horizontalPadding(AppDensity.of(context).isCompact),
      vertical: 4,
    ),
    child: _buildQueryDisplay(showLabel: false, expand: true),
  );

  /// לחצן עין לכיבוי/הפעלה קבועים של התצוגה המקדימה של תוצאות — כמו בספרייה.
  Widget _buildPreviewToggleButton() {
    return BlocBuilder<SettingsBloc, SettingsState>(
      buildWhen: (p, c) => p.searchShowPreview != c.searchShowPreview,
      builder: (context, settingsState) {
        final showPreview = settingsState.searchShowPreview;
        return BarButton.icon(
          compact: AppDensity.of(context).isCompact,
          tooltip: showPreview ? 'הסתר תצוגה מקדימה' : 'הצג תצוגה מקדימה',
          icon: showPreview
              ? FluentIcons.eye_24_filled
              : FluentIcons.eye_24_regular,
          selected: showPreview,
          onPressed: () {
            final next = !showPreview;
            if (!next) {
              final closePreview = widget.onClosePreview;
              if (closePreview != null) {
                closePreview();
              } else {
                widget.tab.previewTarget.value = null;
              }
            }
            context.read<SettingsBloc>().add(UpdateSearchShowPreview(next));
          },
        );
      },
    );
  }

  /// לחיצה על מילות החיפוש פותחת עריכה. התווית מוצגת בפריסה רחבה רק כשנותר
  /// לשדה עצמו הרוחב המזערי, אחרי מדידת המקום שהפקדים השאירו למרכז.
  Widget _buildQueryDisplay({required bool showLabel, bool expand = false}) {
    final queryDisplay = OtzariaSearchDisplayBar(
      icon: FluentIcons.edit_24_regular,
      tooltip: 'ערוך חיפוש',
      onTap: widget.onEditSearch,
      child: ScrollConfiguration(
        behavior: ScrollConfiguration.of(context).copyWith(scrollbars: false),
        child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: SearchTermsDisplay(
            tab: widget.tab,
            query: widget.query,
          ),
        ),
      ),
    );
    return LayoutBuilder(
      builder: (context, constraints) {
        // "חיפוש" בכתב עדין, ואחריו תיאור החיפוש.
        final labelStyle = TextStyle(
          fontSize: AppTokens.fontMD,
          fontWeight: FontWeight.w300,
          color: Theme.of(context).colorScheme.onSurfaceVariant,
        );
        var labelFits = showLabel;
        if (showLabel) {
          final painter = TextPainter(
            text: TextSpan(
              text: widget.label,
              style: DefaultTextStyle.of(context).style.merge(labelStyle),
            ),
            textDirection: Directionality.of(context),
            textScaler: MediaQuery.textScalerOf(context),
            locale: Localizations.maybeLocaleOf(context),
            maxLines: 1,
          )..layout();
          try {
            labelFits =
                constraints.maxWidth >=
                ReaderNavCenter.minTitleWidth +
                    AppTokens.spaceSM +
                    painter.width;
          } finally {
            painter.dispose();
          }
        }
        return Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (labelFits) ...[
              Text(widget.label, style: labelStyle),
              const SizedBox(width: AppTokens.spaceSM),
            ],
            Flexible(
              fit: expand ? FlexFit.tight : FlexFit.loose,
              child: queryDisplay,
            ),
          ],
        );
      },
    );
  }
}
