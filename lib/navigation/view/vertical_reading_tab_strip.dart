import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:otzaria/core/windowing/cross_window_tab_drag.dart';
import 'package:otzaria/navigation/view/reading_tab_strip.dart';
import 'package:otzaria/navigation/view/tab_context_menu.dart';
import 'package:otzaria/navigation/view/tab_visuals.dart';
import 'package:otzaria/settings/l10n/settings_l10n_exports.dart';
import 'package:otzaria/tabs/bloc/tabs_bloc.dart';
import 'package:otzaria/tabs/bloc/tabs_event.dart';
import 'package:otzaria/tabs/bloc/tabs_state.dart';
import 'package:otzaria/tabs/models/searching_tab.dart';
import 'package:otzaria/tabs/models/tab.dart';
import 'package:otzaria/theme/app_tokens.dart';
import 'package:otzaria/widgets/misc/app_menu_exports.dart';
import 'package:otzaria/widgets/misc/middle_click_autoscroll.dart';

/// גובה שורת כרטיסיה בעמודה האנכית.
const double kVerticalTabHeight = 38;

/// רוחב העמודה במצב מכווץ — רק אייקוני סוג הכרטיסיה.
const double kCollapsedTabsColumnWidth = 48;

/// רשימת כרטיסיות העיון כעמודה אנכית, בסגנון הכרטיסיות האנכיות של Edge.
///
/// נשענת על אותה [ReadingTabStrip] של הרצועה האופקית, כדי שהגרירה תמשיך
/// לשרת גם את פיצול החלוניות (אותו מטען מתקבל ב-`PaneDropTarget`).
class VerticalReadingTabStrip extends StatefulWidget {
  /// במצב מכווץ מוצג רק אייקון, והכותרת עוברת ל-tooltip.
  final bool collapsed;

  /// רוחב העמודה — דרוש לכרטיסיה הצפה בגרירה.
  final double width;

  const VerticalReadingTabStrip({
    super.key,
    required this.collapsed,
    required this.width,
  });

  @override
  State<VerticalReadingTabStrip> createState() =>
      _VerticalReadingTabStripState();
}

class _VerticalReadingTabStripState extends State<VerticalReadingTabStrip> {
  /// הכרטיסיה שהעכבר מעליה. שדה ולא משתנה מקומי: בנייה מחדש של העמודה הייתה
  /// מוחקת את ה-X מתחת לסמן לפני שהלחיצה עליו נורית.
  OpenedTab? _hoveredTab;

  /// אותו מנגנון כמו ברצועה האופקית; בלעדיו העמודה קולטת כרטיסיות מחלונות
  /// אחרים אבל לא מוציאה אליהם.
  final CrossWindowTabDrag _crossWindowDrag = CrossWindowTabDrag();

  @override
  void dispose() {
    _crossWindowDrag.dispose();
    super.dispose();
  }

  void _closeTab(OpenedTab tab) {
    final selectedTabs = context.read<TabsBloc>().state.selectedTabs;
    if (selectedTabs.length > 1 && selectedTabs.contains(tab)) {
      closeSelectedTabsWithHistory(context);
      return;
    }
    closeTabWithHistory(context, tab);
  }

  @override
  Widget build(BuildContext context) {
    return BlocBuilder<TabsBloc, TabsState>(
      buildWhen: TabsState.changedBesidesActivePane,
      builder: (context, state) {
        // MouseRegion.onExit אינו נורה כששורת הכרטיסיה מוסרת מהעץ, ולכן סגירת
        // הכרטיסיה שהסמן מעליה הייתה משאירה הפניה חזקה אליה עד הריחוף הבא.
        final hovered = _hoveredTab;
        if (hovered != null && !state.tabs.any((t) => identical(t, hovered))) {
          _hoveredTab = null;
        }

        if (!state.hasOpenTabs) return const SizedBox.shrink();

        final tabsWithTwin = tabsWithTwinTitle(state.tabs);
        return buildTabsReadingTabStrip(
          context,
          state: state,
          crossWindowDrag: _crossWindowDrag,
          axis: Axis.vertical,
          scrollable: true,
          crossExtent: widget.width,
          widths: [for (final _ in state.tabs) kVerticalTabHeight],
          tabBuilder: (tab, index, extent) => SizedBox(
            height: extent,
            child: _buildTab(
              context,
              tab,
              index,
              state,
              showLocationInTitle: tabsWithTwin.contains(tab),
            ),
          ),
        );
      },
    );
  }

  Widget _buildTab(
    BuildContext context,
    OpenedTab tab,
    int index,
    TabsState state, {
    required bool showLocationInTitle,
  }) {
    return _wrapWithTabPointer(
      context,
      tab,
      index,
      state,
      child: AppContextMenuRegion(
        menuBuilder: (menuCtx, _) => buildTabContextMenuEntries(
          context,
          tab,
          state,
          onCloseTab: _closeTab,
          onCloseSelectedTabs: () => closeSelectedTabsWithHistory(context),
          isVertical: true,
        ),
        child: StatefulBuilder(
          builder: (context, setLocalState) {
            final isHovered = identical(_hoveredTab, tab);
            return MouseRegion(
              onEnter: (_) => setLocalState(() => _hoveredTab = tab),
              onExit: (_) => setLocalState(() {
                if (identical(_hoveredTab, tab)) _hoveredTab = null;
              }),
              child: _VerticalTabRow(
                tab: tab,
                collapsed: widget.collapsed,
                isSelected: index == state.currentTabIndex,
                isInSelection: state.selectedTabs.contains(tab),
                isHovered: isHovered,
                showLocationInTitle: showLocationInTitle,
                onClose: () => _closeTab(tab),
              ),
            );
          },
        ),
      ),
    );
  }

  /// בחירה מרובה ולחצן אמצעי מטופלים ב-pointer-down (לחיצה ימנית אינה בוחרת),
  /// והבחירה עצמה ב-onTap.
  ///
  /// ה-onTap הכרחי ולא רק נוח: בלעדיו הגרירה המיידית היא היחידה בזירת המחוות
  /// כאן, זוכה בה כבר בלחיצה ללא תזוזה, והלחיצה נבלעת כגרירה.
  Widget _wrapWithTabPointer(
    BuildContext context,
    OpenedTab tab,
    int index,
    TabsState state, {
    required Widget child,
  }) {
    return Listener(
      onPointerDown: (event) {
        if (event.buttons == 4) {
          _closeTab(tab);
          return;
        }
        if (event.buttons != 1) return;
        applyTabSelectionClick(context, tab, state);
      },
      child: GestureDetector(
        onTap: () {
          if (isMultiSelectModifierPressed ||
              HardwareKeyboard.instance.isShiftPressed) {
            return;
          }
          _activate(context, tab);
        },
        child: AutoScrollBarrier(
          child: TabActivationRegion(
            selected: index == state.currentTabIndex,
            label: tab.title,
            onActivate: () => _activate(context, tab),
            child: child,
          ),
        ),
      ),
    );
  }
}

/// בחירה בכרטיסיה; ה-state שנתפס ב-build עלול להיות מיושן עד הלחיצה.
void _activate(BuildContext context, OpenedTab tab) {
  final bloc = context.read<TabsBloc>();
  final target = bloc.state.tabs.indexOf(tab);
  if (target != -1 && target != bloc.state.currentTabIndex) {
    bloc.add(SetCurrentTab(target));
  }
}

/// שורת כרטיסיה אחת בעמודה: אייקון סוג, כותרת, נעץ ו-X.
class _VerticalTabRow extends StatelessWidget {
  final OpenedTab tab;
  final bool collapsed;
  final bool isSelected;
  final bool isInSelection;
  final bool isHovered;
  final bool showLocationInTitle;
  final VoidCallback onClose;

  const _VerticalTabRow({
    required this.tab,
    required this.collapsed,
    required this.isSelected,
    required this.isInSelection,
    required this.isHovered,
    required this.showLocationInTitle,
    required this.onClose,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final background =
        TabStateColors.background(
          context,
          selected: isSelected,
          inSelection: isInSelection,
        ) ??
        TabStateColors.hover(context, hovered: isHovered, selected: false) ??
        Colors.transparent;

    final leading = buildTabTypeIcon(context, tab);
    // במצב מכווץ ה-X רק בריחוף, כדי לא להעמיס על העמודה הצרה.
    final showClose = collapsed ? isHovered : (isSelected || isHovered);

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: background,
          borderRadius: AppTokens.borderRadiusAll,
          border: isInSelection
              ? Border.all(
                  color: TabStateColors.border(context, inSelection: true)!,
                  width: AppTokens.multiSelectedBorderWidth,
                )
              : null,
        ),
        child: DefaultTextStyle(
          style: TextStyle(
            color: cs.onSurface,
            fontSize: 14,
            fontWeight: isSelected ? FontWeight.w600 : FontWeight.normal,
          ),
          child: LiveTabTitleBuilder(
            tab: tab,
            builder: (context, displayTitle, tooltipMessage, titleLocation) {
              final title = tabTitleBesideContentIcon(tab, displayTitle);
              final platform = Theme.of(context).platform;
              final mobile =
                  platform == TargetPlatform.android ||
                  platform == TargetPlatform.iOS;
              BuildContext? titleContext;
              return TabTitleTooltip(
                message: tooltipMessage,
                title: collapsed ? displayTitle : title,
                alwaysShow: collapsed,
                // בנייד לחיצה ארוכה שמורה לתפריט הכרטיסייה.
                triggerMode: collapsed && !mobile
                    ? TooltipTheme.of(context).triggerMode ??
                          TooltipTriggerMode.longPress
                    : TooltipTriggerMode.manual,
                anchorContext: collapsed ? null : () => titleContext,
                child: Padding(
                  padding: EdgeInsetsDirectional.only(
                    start: collapsed ? 0 : 8,
                    end: collapsed ? 0 : 4,
                  ),
                  child: collapsed
                      // במצב מכווץ מוצג אייקון בלבד, ולכן ה-tooltip הוא המקור היחיד לשם.
                      ? Stack(
                          children: [
                            Positioned.fill(
                              child: Center(
                                child: leading ?? buildTabFallbackIcon(context),
                              ),
                            ),
                            if (showClose)
                              PositionedDirectional(
                                top: 0,
                                end: 0,
                                child: _buildCloseButton(context, extent: 16),
                              ),
                          ],
                        )
                      : Row(
                          children: [
                            // הנעץ בתחילת השורה ולחיץ, כמו ברצועה העליונה (q10 Q14 C).
                            if (tab.isPinned) ...[
                              TabPinButton(
                                tooltip: context.settingsText('בטל הצמדה'),
                                onPressed: () => context.read<TabsBloc>().add(
                                  TogglePinTab(tab),
                                ),
                              ),
                              const SizedBox(width: AppTokens.spaceSM),
                            ],
                            if (leading != null) ...[
                              leading,
                              const SizedBox(width: 6),
                            ],
                            Expanded(
                              child: Builder(
                                builder: (context) {
                                  titleContext = context;
                                  return buildFadedTabTitle(
                                    context,
                                    title,
                                    location: titleLocation,
                                    bookTitle:
                                        !showLocationInTitle &&
                                            tab is! SearchingTab
                                        ? tab.title
                                        : null,
                                  );
                                },
                              ),
                            ),
                            if (showClose)
                              _buildCloseButton(context, extent: 24),
                          ],
                        ),
                ),
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _buildCloseButton(BuildContext context, {required double extent}) {
    return TabCloseButton(
      tooltip: context.settingsText('סגור כרטיסייה'),
      size: Size.square(extent),
      iconSize: 12,
      onPressed: onClose,
    );
  }
}
