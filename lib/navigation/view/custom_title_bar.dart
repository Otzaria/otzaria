import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:otzaria/navigation/title_bar_flyout_controller.dart';
import 'package:otzaria/android_update/view/android_update_view.dart';

import 'package:otzaria/theme/app_density.dart';
import 'package:otzaria/theme/app_tokens.dart';
import 'package:otzaria/widgets/controls/bar_button.dart';
import 'package:otzaria/theme/layout_tokens.dart';
import 'package:otzaria/plugins/view/safe_mode_controls.dart';
import 'package:otzaria/work_status/work_status_title_chips.dart';
import 'package:otzaria/core/windowing/app_drag_to_move_area.dart';
import 'package:otzaria/core/windowing/app_window_caption.dart';
import 'package:otzaria/core/windowing/app_window_scope.dart';
import 'package:otzaria/core/windowing/device_chrome.dart';
import 'package:otzaria/core/windowing/window_caption_hit_test.dart';
import 'package:otzaria/core/windowing/window_fullscreen_cubit.dart';
import 'package:otzaria/core/windowing/window_fullscreen_top_bar.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:otzaria/core/windowing/app_window_keys.dart';
import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:otzaria_icons/otzaria_icons.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/navigation/bloc/navigation_bloc.dart';
import 'package:otzaria/shortcuts/shortcut_helper.dart';
import 'package:otzaria/shortcuts/shortcut_validator.dart';
import 'package:otzaria/navigation/bloc/navigation_state.dart';
import 'package:otzaria/navigation/view/tab_context_menu.dart';
import 'package:otzaria/navigation/view/tab_search_menu.dart';
import 'package:otzaria/navigation/view/tab_visuals.dart';
import 'package:otzaria/widgets/misc/middle_click_autoscroll.dart';
import 'package:otzaria/theme/app_surfaces.dart';
import 'package:otzaria/tabs/bloc/tabs_bloc.dart';
import 'package:otzaria/tabs/bloc/tabs_state.dart';
import 'package:otzaria/tabs/bloc/tabs_event.dart';
import 'package:otzaria/tabs/models/pdf_tab.dart';
import 'package:otzaria/tabs/models/searching_tab.dart';
import 'package:otzaria/tabs/models/combined_tab.dart';
import 'package:otzaria/core/windowing/cross_window_tab_drag.dart';
import 'package:otzaria/tabs/models/tab.dart';
import 'package:otzaria/tabs/models/tool_tab.dart';
import 'package:otzaria/tools/tool_catalog_entry.dart';
import 'package:otzaria/history/view/history_screen.dart';
import 'package:otzaria/widgets/misc/app_menu_exports.dart';
import 'package:otzaria/bookmarks/view/bookmark_screen.dart';
import 'package:otzaria/workspaces/bloc/workspace_bloc.dart';
import 'package:otzaria/workspaces/view/workspace_switcher_dialog.dart';
import 'package:otzaria/utils/ui/fullscreen_helper.dart';
import 'package:otzaria/history/bloc/history_bloc.dart';
import 'package:otzaria/history/bloc/history_event.dart';
import 'package:otzaria/library/bloc/library_bloc.dart';
import 'package:otzaria/library/bloc/library_state.dart';
import 'package:otzaria/plugins/bloc/plugin_system_bloc.dart';
import 'package:otzaria/plugins/services/plugin_new_tab_page_registry.dart';
import 'package:otzaria/settings/settings_exports.dart';
import 'package:otzaria/tour/tour_target_keys.dart';
import 'package:otzaria/update/my_update_widget.dart';
import 'package:otzaria/widgets/controls/app_icon_button.dart';
import 'package:otzaria/navigation/view/tab_background_painter.dart';
import 'package:otzaria/widgets/dialogs/dialog_teardown.dart';

/// שורת הכותרת בסגנון הקריאה, ברקע הקריאה ובלי קו: בעיון עם כרטיסייה פתוחה
/// ובחיפוש, כשהכרטיסיות ברצועה שבשורה והפעילה מתמזגת עם הקריאה. במצב
/// "כרטיסיות בצד" אין בשורה כרטיסיות, והיא כרום כמו בכל מסך אחר (DD-18). בחלון
/// צר הכרטיסיות חוזרות לשורה שנייה, ולכן גם הסגנון. חלון צר ונמוך (טלפון
/// לרוחב) נשאר כמו חלון רחב ([WindowClass.usesSideNavigationOf]).
///
/// משותף לשורה עצמה ולצבע שורת הסטטוס ב-Android (`_EdgeToEdgeShell`).
bool titleBarUsesReaderStyle(
  BuildContext context, {
  required Screen screen,
  required bool hasOpenTabs,
  required bool readingTabsOnSide,
}) {
  final showsReading =
      screen == Screen.search || (screen == Screen.reading && hasOpenTabs);
  final sideTabs =
      readingTabsOnSide && WindowClass.usesSideNavigationOf(context);
  return showsReading && !sideTabs;
}

class CustomTitleBar extends StatefulWidget {
  final VoidCallback? onReadingSettingsPressed;
  final bool isReadingSettingsPanelOpen;

  const CustomTitleBar({
    super.key,
    this.onReadingSettingsPressed,
    this.isReadingSettingsPanelOpen = false,
  });

  @override
  State<CustomTitleBar> createState() => _CustomTitleBarState();
}

/// סמן ל-hit-test על רכיבי שורת הטאבים (טאבים וחיצי גלילה), לזיהוי לחיצה כפולה
/// עליהם כדי לדלג על maximize/restore (ראה [_CustomTitleBarState._hitTestTab]).
const String _kTabHitMarker = 'custom-title-bar-tab';

/// סמן ל-hit-test על כפתור הסגירה של טאב, כדי שלחיצה עליו לא תבחר את הטאב
/// ב-onPointerDown (ראה [_CustomTitleBarState._hitTestCloseButton]).
const String _kTabCloseButtonHitMarker = 'custom-title-bar-tab-close';

const double _kAppBarControlsWidth = 105.0;
const double _kWindowCaptionButtonsWidth = 138.0;

/// רוחב מרבי לטאב בודד: טאב לא נמתח מעבר לזה גם כשיש מעט טאבים ומלא מקום.
const double _kTabMaxWidth = 140.0;

/// רוחב מרבי לגלולת שולחן העבודה: עד 160 לשם, ועוד האייקון והריפוד.
const double _kWorkspaceNameMaxWidth = 200.0;

/// מתחת לרוחב הזה כפתור ה-X מוצג בשורת הכרטיסיה רק בטאב הנבחר (כמו כרום).
/// בטאב אחר הוא מופיע בריחוף מעל התוכן ([_CustomTitleBarState._hoverCloseSlots]),
/// כדי שלחיצה למעבר לא תיפול עליו ותסגור (issue #3797).
const double _kTabCloseHideBelowWidth = 80.0;

/// רוחב כפתור ה-X בכרטיסיה. בכרטיסיה צרה הוא מצטמצם (ראו [_kTabCloseMaxShare]).
const double _kTabCloseExtent = 25.0;

/// הרוחב המזערי של אזור הלחיצה של ה-X. מתחתיו ה-X אינו מוצג בשורת הכרטיסיה
/// (ה-X שבריחוף מוצג בצד גם בכרטיסיה הזעירה ביותר, ושם הוא מצטמצם עד חצי
/// מהחלונית — ראו [_CustomTitleBarState._hoverCloseSlots]).
///
/// ⚠️ נשאר 10 גם כשהאייקון 12 ([_kTabCloseIconSize]): הגליף גולש פיקסל לכל צד
/// בכרטיסיה הצרה ביותר, אבל אזור הסגירה לא גדל. אזור גדול יותר היה הופך לחיצה
/// במרכז כרטיסיה צרה לסגירה במקום בחירה (issue #3276), ושני ה-X של לשונית
/// מפוצלת היו תופסים יותר מחצי ממנה.
const double _kTabCloseMinExtent = 10.0;

/// גודל אייקון ה-X, כמו בעמודה האנכית (q10 Q14 C).
const double _kTabCloseIconSize = 12.0;

/// החלק המרבי של ה-X מרוחב התוכן (בלשונית מפוצלת — מחצי שלה), כדי שלחיצה על
/// כרטיסיה צרה תבחר אותה ולא תסגור. לא פחות מ-[_kTabCloseMinExtent].
const double _kTabCloseMaxShare = 1 / 3;

/// אזור הבחירה שה-X שבריחוף משאיר לפניו: הוא נדחק לעבר קצה הכרטיסיה רק כשאין
/// לו מקום בתוכה בלי לצמצם את האזור הזה, ולא יותר מזה (issue #3797).
const double _kTabHoverCloseMinSelectWidth = _kTabCloseExtent;

/// ריפודי הכרטיסיה לפי רוחבה: בכרטיסיה צרה הם מתכווצים בהדרגה (8→3, 6→3) —
/// אחרת ריפוד קבוע של ~28px בולע את כל הרוחב והכרטיסיה (שאין לה רקע משלה)
/// נעלמת. [scale] הוא 1 ברוחב מלא ו-0 בצרה ביותר.
({double scale, double outer, double inner}) _tabPads(double tabWidth) {
  final scale = ((tabWidth - 40) / 40).clamp(0.0, 1.0);
  return (scale: scale, outer: 3 + 3 * scale, inner: 3 + 5 * scale);
}

/// הרוחב שנשאר לתוכן הכרטיסיה אחרי המפריד, הריפודים ורווח הטאב הנבחר.
double _tabContentWidth(double tabWidth, int index, {required bool selected}) {
  final pads = _tabPads(tabWidth);
  return tabWidth -
      1 -
      pads.outer -
      (index == 0 ? 0 : pads.outer) -
      2 * pads.inner -
      (selected ? 4 : 0);
}

/// X שמופיע בריחוף: המרחק מקצה הסוף של הכרטיסיה, רוחבו, והחלונית שהוא סוגר
/// (null — הכרטיסיה כולה).
typedef _HoverCloseSlot = ({double end, double width, OpenedTab? pane});

/// רוחב ההדרגה שבה הכותרת נעלמת לפני ה-X שבריחוף.
const double _kTabHoverCloseFade = 4.0;

/// מידת אייקון סוג הכרטיסיה שלצד הכותרת, כולל הרווח שאחריו. הנעץ מחושב לפי
/// רוחב הכרטיסיה ([_tabPinGaps]).
const double _kTabLeadingIconExtent = 18.0;

/// הרווחים לפני הנעץ ואחריו: 4 ו-4 בכרטיסיה רחבה, ובכרטיסיה צרה 0 ו-2, כך
/// שהנעץ נצמד לכותרת כשיש הרבה כרטיסיות (LQ-14). [padScale] כמו בריפודי
/// הכרטיסיה: 1 ברוחב מלא, 0 בצרה ביותר. 2 אחרי הנעץ נשאר גם בצרה: עיגול
/// הריחוף של הנעץ לא נוגע באות הראשונה.
({double start, double end}) _tabPinGaps(double padScale) =>
    (start: 4 * padScale, end: 2 + 2 * padScale);

/// רוחב מזערי לטאב הנבחר: מבטיח שכפתור ה-X שלו תמיד נכנס (כמו כרום).
/// כשהחלוקה השווה יורדת מתחת לזה, שאר הטאבים מתחלקים ביתרה.
const double _kTabSelectedMinWidth = 60.0;

/// מתחת לרוחב הזה הריפודים בולעים את כל רוחב הכרטיסיה ולא נותר בה פיקסל
/// לכותרת, לאייקונים או ל-X — ולכן התוכן שלה אינו נבנה כלל.
const double _kTabContentMinWidth = 12.0;

/// מתחת לרוחב הזה כרטיסייה לא מציגה אייקון סוג (PDF, כלי) ופסים מפרידים.
const double _kTabIconMinWidth = 100.0;

/// הרקע של הכרטיסיה ממשיך מתחת לסרגל בפיקסל אחד: התוכן שמתחתיו מכסה אותו, וקצהו
/// המוחלק ברוחב שברירי נמהל בצבע הכרטיסיה ולא ברקע הסרגל (קו בהיר דק).

/// רדיוס הקשת שמחברת את תחתית הכרטיסייה הנבחרת לסרגל. זו צורת הכרטיסייה ולא
/// פינת רכיב, ולכן אינה ברדיוס 8.

/// רוחבי הטאבים בשורה: הנבחר עשוי להיות רחב מהשאר (ראה [_kTabSelectedMinWidth]).
typedef _TabWidths = ({double selected, double unselected});

class _CustomTitleBarState extends State<CustomTitleBar> {
  /// גובה הסרגל, לפי הצפיפות (#4787). הכרטיסייה מציירת בתוך כל גובה הסרגל,
  /// כדי שגלילה לא תחתוך את רקעה. גוף הכרטיסייה ממורכז, והרקע נמשך עד לתוכן
  /// שמתחתיה.
  double get _topBarHeight => AppDensity.of(context).captionHeight;

  /// גובה גוף הכרטיסיה, בלי המפריד שלצדה.
  double get _tabBodyHeight => AppDensity.of(context).tabBodyHeight;

  // האם העכבר נמצא כרגע מעל שורת הטאבים. בעת סגירת טאב כשהעכבר בפנים מקפיאים
  // את רוחב הטאבים (ראה _pinnedTabWidths) כדי שכפתור ה-X של הטאב הבא יישאר תחת
  // הסמן וסגירות רצופות יפעלו.
  bool _pointerInsideTabStrip = false;

  // כשאינו null, כל הטאבים מצוירים ברוחבים הקפואים האלה במקום ברוחב המחושב.
  // מוגדר בסגירה (כשהעכבר בפנים) ומשוחרר ביציאת העכבר מהשורה (כמו כרום).
  _TabWidths? _pinnedTabWidths;

  // הרוחבים המחושבים האחרונים לטאב, לשימוש כערך הקפיאה בסגירה.
  _TabWidths? _lastComputedTabWidths;

  // הבחירה נדחית לשחרור כדי שתחילת גרירה לא תחליף את התצוגה.
  OpenedTab? _pendingTabSelection;

  // הטאב שהעכבר מעליו. שדה ולא משתנה מקומי ב-_buildTab: rebuild של ההורה היה
  // מאפס אותו, וה-X שמוצג רק בריחוף היה נמחק מתחת לסמן לפני שהלחיצה נורית.
  final _hoveredTab = ValueNotifier<OpenedTab?>(null);

  // הסמן נכנס לכרטיסיה היישר במקום ה-X שבריחוף, ועוד לא זז ממנו: ה-X מוסתר
  // כדי שלחיצה שם תבחר ולא תסגור (issue #3797).
  final _hoverCloseHeld = ValueNotifier<bool>(false);

  // מקום הלחיצה האחרונה על X, עד שהסמן זז. הכרטיסיה שנכנסת אחרי הסגירה
  // מתחת לסמן העומד שם מציגה את ה-X שלה מיד, לסגירה רצופה.
  Offset? _closePressPosition;

  /// עולה בכל שינוי של ערך שהסרגל קורא מ-context; חלק מ-[_tabItemInputs].
  int _dependencyGeneration = 0;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _dependencyGeneration++;
  }

  // רצועת הכרטיסיות, לבדיקה ישירה אם נקודה מעל כרטיסיה כשדיאלוג פתוח.
  final _tabStripKey = GlobalKey();

  // רוחב אזור הטאבים שנמדד בפריים הקודם (ע"י LayoutBuilder נפרד). הרשימה
  // נבנית עם הערך הזה ולא תחת ה-LayoutBuilder — אחרת Tooltip/OverlayPortal
  // שבטאב מופעל בזמן layout וזורק "_RenderLayoutBuilder was mutated".
  double? _tabsAreaWidth;

  /// בודק אם הנקודה הגלובלית פוגעת ברכיב של שורת הטאבים — טאב או חץ גלילה
  /// (מסומן ב-[_kTabHitMarker]). משמש כדי לדלג על maximize בלחיצה כפולה עליהם,
  /// בלי להסתמך על gesture arena.
  bool _hitTestTab(BuildContext context, Offset globalPosition) =>
      _hitTestMarker(context, globalPosition, _kTabHitMarker);

  /// בודק אם הנקודה הגלובלית פוגעת בכפתור הסגירה של טאב (מסומן ב-
  /// [_kTabCloseButtonHitMarker]). משמש כדי שלחיצה על ה-X לא תבחר את הטאב
  /// ב-onPointerDown — בחירה שם גורמת ל-rebuild שמשמיד את ה-IconButton
  /// לפני שה-onPressed שלו יורה, כך שהטאב מתחלף במקום להיסגר.
  bool _hitTestCloseButton(BuildContext context, Offset globalPosition) =>
      _hitTestMarker(context, globalPosition, _kTabCloseButtonHitMarker);

  /// האם הנקודה הגלובלית פוגעת ב-[RenderMetaData] שסומן ב-[marker].
  bool _hitTestMarker(
    BuildContext context,
    Offset globalPosition,
    String marker,
  ) {
    final result = HitTestResult();
    WidgetsBinding.instance.hitTestInView(
      result,
      globalPosition,
      View.of(context).viewId,
    );
    return result.path
        .map((entry) => entry.target)
        .whereType<RenderMetaData>()
        .any((target) => target.metaData == marker);
  }

  /// maximize/restore בלחיצה כפולה על האזור הריק שבשורת הטאבים (כמו DragToMoveArea).
  Future<void> _onTabsAreaDoubleTap() async {
    if (!DeviceChrome.hasWindowCaption) return;
    final window = AppWindowScope.controllerOf(context);
    final isMaximized = await window.isMaximized();
    if (isMaximized) {
      await window.unmaximize();
    } else {
      await window.maximize();
    }
  }

  bool _isReadingScreen(NavigationState navState) =>
      navState.currentScreen == Screen.reading ||
      navState.currentScreen == Screen.search;

  /// בחלון צר הכרטיסיות בשורה שנייה. בחלון צר ונמוך (טלפון קטן לרוחב) הן
  /// נשארות בשורת הכותרת: שורה שנייה שם הייתה עוד 40 מ־320 (q12 Q8).
  bool _useStackedTabs(BuildContext context, NavigationState navState) {
    if (!_isReadingScreen(navState)) return false;
    return !WindowClass.usesSideNavigationOf(context);
  }

  /// במצב "בצד" הכרטיסיות מוצגות בעמודה אנכית שבמסך הראשי, ולכן הרצועה
  /// שבכותרת אינה נבנית כלל. בחלון צר — שורה שנייה, כמו בלי "בצד".
  bool _useSideTabs(
    BuildContext context,
    NavigationState navState,
    SettingsState settingsState,
  ) {
    if (!_isReadingScreen(navState) || !settingsState.readingTabsOnSide) {
      return false;
    }
    return WindowClass.usesSideNavigationOf(context);
  }

  @override
  Widget build(BuildContext context) {
    return BlocBuilder<NavigationBloc, NavigationState>(
      builder: (context, navState) {
        return BlocBuilder<SettingsBloc, SettingsState>(
          // הכותרת מציגה רק אלה, וגרירת סליידר גופן לא תבנה מחדש כל כרטיסיה.
          // הקיצורים נקראים מ-Settings ב-build, ולכן נבדקת זהות המפה.
          buildWhen: (previous, current) =>
              previous.readingTabsOnSide != current.readingTabsOnSide ||
              !identical(previous.shortcuts, current.shortcuts),
          builder: (context, settingsState) {
            final isFullscreen = context.select(
              (WindowFullscreenCubit cubit) => cubit.state,
            );
            final stackedTabs = _useStackedTabs(context, navState);
            final useReaderStyle = titleBarUsesReaderStyle(
              context,
              screen: navState.currentScreen,
              hasOpenTabs: context.select(
                (TabsBloc bloc) => bloc.state.hasOpenTabs,
              ),
              readingTabsOnSide: settingsState.readingTabsOnSide,
            );
            // ⚠️ **גובה אחד, בלי "גשר".** גרסה קודמת הוסיפה כאן חמשה
            // פיקסלים כדי שהכרטיסיה תוכל לצייר מתחת לעצמה, והתוצאה הייתה
            // ההפוכה: הסרגל התארך, התוכן נדחף למטה, והרצועה שבין הכרטיסיות
            // לתוכן רק גדלה.
            //
            // הפס נסגר מבפנים, ולא בהרחבה: הכרטיסיה מציירת עד תחתית הסרגל,
            // וזה בתוך הגבולות
            // הקיימים — ולכן שום דבר אינו צריך להזמין מקום, ושום דבר אינו
            // נצבע מעליה.
            // "לבן" (#2850): קו כהה דק בתחתית השורה גם בסגנון הקריאה. הכרטיסיה
            // הפעילה מכסה אותו מתחתיה ומוקפת באותו קו (TabBackgroundPainter),
            // ולכן היא ממשיכה לתוך סרגל הספר כמו לשונית.
            final regionBorder = AppSurfaces.regionBorder(context);
            final topBar = SizedBox(
              height: _topBarHeight,
              child: Stack(
                clipBehavior: Clip.none,
                children: [
                  Container(
                    clipBehavior: Clip.none,
                    decoration: BoxDecoration(
                      color: useReaderStyle
                          ? AppSurfaces.readerBackground(context)
                          : AppSurfaces.panelBackground(context),
                      border: useReaderStyle && regionBorder == null
                          ? null
                          : Border(
                              bottom: BorderSide(
                                color:
                                    regionBorder ??
                                    AppSurfaces.subtleDivider(
                                      Theme.of(context).colorScheme,
                                    ),
                              ),
                            ),
                    ),
                    child: Row(
                      children: [
                        // כפתורי פעולה (היסטוריה וכו') - תמיד מוצגים
                        SizedBox(
                          height: _topBarHeight,
                          child: Center(child: _buildActionButtons(context)),
                        ),

                        // תוכן הכותרת (טאבים או כותרת רגילה)
                        Expanded(
                          child: _buildContent(
                            context,
                            navState,
                            settingsState,
                          ),
                        ),

                        if (!kIsWeb && Platform.isAndroid)
                          const AndroidUpdateIndicator(),

                        // כפתורי חלון (רק בדסקטופ)
                        if (DeviceChrome.hasWindowCaption)
                          SizedBox(
                            height: _topBarHeight,
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const WorkStatusTitleChips(),
                                const SafeModeTitleBarIndicator(),
                                const ManagedUpdateTitleBarIndicator(),
                                _buildFullscreenCaptionButton(
                                  context,
                                  isFullscreen,
                                ),
                                SizedBox(
                                  width: isFullscreen
                                      ? null
                                      : _kWindowCaptionButtonsWidth,
                                  child: AppWindowCaption(
                                    brightness: Theme.of(context).brightness,
                                    fullscreen: isFullscreen,
                                    tooltips: AppWindowCaptionTooltips(
                                      minimize: context.settingsText('מזער'),
                                      maximize: context.settingsText('הגדל'),
                                      restore: context.settingsText('שחזר'),
                                      close: context.settingsText('סגור'),
                                    ),
                                    onMinimize: isFullscreen
                                        ? () async {
                                            // נלקח לפני ה-await: אחריו ה-context
                                            // עלול כבר לא להיות מותקן.
                                            final window =
                                                AppWindowScope.controllerOf(
                                                  context,
                                                );
                                            await FullscreenHelper.toggleFullscreen(
                                              context,
                                              false,
                                            );
                                            await window.minimize();
                                          }
                                        : null,
                                  ),
                                ),
                              ],
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            );

            if (!stackedTabs) return topBar;
            // טלפון לאורך: שורה אחת במקום שתיים (כותרת + כרטיסיות).
            if (!DeviceChrome.hasWindowCaption) {
              return _buildPhoneChromeRow(context, useReaderStyle);
            }

            return Column(
              mainAxisSize: MainAxisSize.min,
              children: [topBar, _buildNarrowTabsRow(context)],
            );
          },
        );
      },
    );
  }

  /// ברירת המחדל תלויה בפלטפורמה, ולכן נלקחת מ-[ShortcutValidator] ולא
  /// משוכפלת כאן.
  static String _shortcutOf(String key) =>
      Settings.getValue<String>(key) ??
      ShortcutValidator.defaultShortcuts[key] ??
      '';

  Widget _buildActionButtons(BuildContext context) {
    final historyShortcut = _shortcutOf('key-shortcut-open-history');
    final bookmarksShortcut = _shortcutOf('key-shortcut-open-bookmarks');
    final workspaceShortcut = _shortcutOf('key-shortcut-switch-workspace');

    // רוחב מינימלי ולא קבוע: כפתור שולחן העבודה מתרחב לגלולה עם השם.
    return ConstrainedBox(
      constraints: const BoxConstraints(
        minWidth: _kAppBarControlsWidth,
        minHeight: double.infinity,
      ),
      child: Stack(
        alignment: Alignment.center,
        children: [
          const Positioned.fill(
            child: AppDragToMoveArea(child: SizedBox.expand()),
          ),
          Center(
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                // לחיצה על כפתורי החלוניות אינה "מחוץ" לחלונית הפתוחה.
                TapRegion(
                  groupId: TitleBarFlyoutController.instance,
                  child: ValueListenableBuilder<TitleBarFlyoutKind?>(
                    valueListenable: TitleBarFlyoutController.instance.openKind(
                      AppWindowKeys.of(context),
                    ),
                    builder: (context, openFlyout, _) => Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        AppIconButton(
                          key: TourTargetKeys.of(context).titleBarHistoryButton,
                          size: AppIconButtonSize.small,
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          icon: const Icon(FluentIcons.history_24_regular),
                          tooltip: context.settingsText(
                            'הצג היסטוריה ({shortcut})',
                            args: {
                              'shortcut':
                                  ShortcutHelper.formatShortcutForDisplay(
                                    historyShortcut,
                                  ),
                            },
                          ),
                          isSelected: openFlyout == TitleBarFlyoutKind.history,
                          onPressed: () => _showHistoryDialog(context),
                        ),
                        AppIconButton(
                          key: TourTargetKeys.of(context)
                              .titleBarBookmarkButton,
                          size: AppIconButtonSize.small,
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          icon: const Icon(
                            FluentIcons.bookmark_multiple_24_regular,
                          ),
                          tooltip: context.settingsText(
                            'הצג סימניות ({shortcut})',
                            args: {
                              'shortcut':
                                  ShortcutHelper.formatShortcutForDisplay(
                                    bookmarksShortcut,
                                  ),
                            },
                          ),
                          isSelected:
                              openFlyout == TitleBarFlyoutKind.bookmarks,
                          onPressed: () => _showBookmarksDialog(context),
                        ),
                        _WorkspaceSwitchButton(
                          key: TourTargetKeys.of(context)
                              .titleBarWorkspaceButton,
                          selected: openFlyout == TitleBarFlyoutKind.workspaces,
                          shortcut: ShortcutHelper.formatShortcutForDisplay(
                            workspaceShortcut,
                          ),
                          onPressed: () => _showSaveWorkspaceDialog(context),
                        ),
                      ],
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

  Widget _buildContent(
    BuildContext context,
    NavigationState navState,
    SettingsState settingsState,
  ) {
    if (_isReadingScreen(navState)) {
      final stacked = _useStackedTabs(context, navState);
      if (stacked || _useSideTabs(context, navState, settingsState)) {
        return Row(
          children: [
            // במצב "בצד" כפתור חיפוש הכרטיסיות יושב בראש העמודה עצמה.
            if (stacked)
              const TabSearchButton(
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
            const Expanded(child: AppDragToMoveArea(child: SizedBox.expand())),
            _buildReadingSettingsButton(context),
          ],
        );
      }
      return _buildReadingTabs(context);
    } else if (navState.currentScreen == Screen.library) {
      return _buildLibraryTitle(context);
    } else {
      return _buildStandardTitle(context, navState);
    }
  }

  Widget _buildLibraryTitle(BuildContext context) {
    return BlocBuilder<LibraryBloc, LibraryState>(
      buildWhen: (previous, current) =>
          previous.currentCategory != current.currentCategory,
      builder: (context, libraryState) {
        final category = libraryState.currentCategory;
        // בתקייה הראשית (הספרייה עצמה) מוצג רק "ספריה" ללא שם קטגוריה;
        // בתקיות פנימיות מתווסף שם הקטגוריה ככותרת משנה.
        final isRoot =
            category == null || identical(category, libraryState.library);
        return _buildPanelTitle(
          context,
          // הקשר 'titleBar' — כאן זה שם המסך ("Library" כמו בסרגל), ולא
          // לשונית ההגדרות שמתורגמת "Seforim Library".
          context.settingsText('ספרייה', context: 'titleBar'),
          subtitle: isRoot ? null : category.title,
        );
      },
    );
  }

  Widget _buildStandardTitle(BuildContext context, NavigationState navState) {
    final title = switch (navState.currentScreen) {
      Screen.settings => 'הגדרות',
      Screen.find => 'איתור',
      Screen.search => 'חיפוש',
      _ => 'אוצריא',
    };
    return _buildPanelTitle(context, context.settingsText(title));
  }

  Widget _buildPanelTitle(
    BuildContext context,
    String title, {
    String? subtitle,
  }) {
    final color = Theme.of(context).colorScheme.onSurfaceVariant;
    final textStyle = TextStyle(
      color: color,
      fontSize: 16,
      fontWeight: FontWeight.bold,
    );
    return Row(
      children: [
        Expanded(
          child: AppDragToMoveArea(
            // גובה השורה קבוע (כפתורי החלון): בהגדלת טקסט הכותרת מצטמצמת.
            child: Center(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  subtitle != null ? '$title: $subtitle' : title,
                  style: textStyle,
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildReadingTabs(BuildContext context) {
    return BlocBuilder<TabsBloc, TabsState>(
      buildWhen: TabsState.changedBesidesActivePane,
      builder: (context, state) {
        if (!state.hasOpenTabs) {
          return AppDragToMoveArea(
            child: Center(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  context.settingsText('עיון'),
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ),
            ),
          );
        }

        return Row(
          children: [
            const TabSearchButton(
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            Expanded(child: _buildScrollableTabsArea(state)),
            const SizedBox(width: 8),
            _buildReadingSettingsButton(context),
          ],
        );
      },
    );
  }

  /// מחשב את רוחב הטאבים כך שכולם יתחלקו בשווה במקום הפנוי, עד תקרה של
  /// [_kTabMaxWidth]. אין רצפה לטאבים שאינם נבחרים: כשיש הרבה טאבים הם ממשיכים
  /// להצטמצם כך שכולם תמיד נכנסים — ללא גלילה וללא חיתוך. הטאב הנבחר לא יורד
  /// מ-[_kTabSelectedMinWidth] כדי שכפתור ה-X שלו יישאר תמיד (כמו כרום).
  _TabWidths _computeTabWidths(double available, int count) {
    if (count <= 0) return (selected: _kTabMaxWidth, unselected: _kTabMaxWidth);
    final ideal = available / count;
    final uniform = ideal < _kTabMaxWidth ? ideal : _kTabMaxWidth;
    if (count == 1 || uniform >= _kTabSelectedMinWidth) {
      return (selected: uniform, unselected: uniform);
    }
    // צפוף: הנבחר שומר רוחב מזערי (אך לא יותר מחצי השורה), השאר מתחלקים ביתרה.
    final selected = math.min(_kTabSelectedMinWidth, available / 2);
    final unselected = math.max(0.0, (available - selected) / (count - 1));
    return (selected: selected, unselected: unselected);
  }

  Widget _buildScrollableTabsArea(TabsState state) {
    final registry = PluginNewTabPageRegistry.instance;
    return ListenableBuilder(
      listenable: registry,
      builder: (context, _) {
        final showNewTabButton = registry.hasActiveRegistration;
        final tabsContent = _buildTabsContent(state);
        final tabWidths = _pinnedTabWidths ?? _lastComputedTabWidths!;
        final visibleTabsWidth = state.tabs.isEmpty
            ? 0.0
            : tabWidths.selected +
                  tabWidths.unselected * (state.tabs.length - 1);

        return Stack(
          children: [
            LayoutBuilder(
              builder: (context, constraints) {
                final reservedForPlus = showNewTabButton ? 32.0 : 0.0;
                final availableForTabs = math.max(
                  0.0,
                  constraints.maxWidth - reservedForPlus,
                );
                if (_tabsAreaWidth == null ||
                    (_tabsAreaWidth! - availableForTabs).abs() > 0.5) {
                  WidgetsBinding.instance.addPostFrameCallback((_) {
                    if (mounted) {
                      setState(() => _tabsAreaWidth = availableForTabs);
                    }
                  });
                }
                return const SizedBox.shrink();
              },
            ),
            tabsContent,
            if (showNewTabButton)
              PositionedDirectional(
                start: visibleTabsWidth,
                top: 4,
                child: MetaData(
                  metaData: _kTabHitMarker,
                  behavior: HitTestBehavior.opaque,
                  child: _buildOpenLibraryButton(context),
                ),
              ),
          ],
        );
      },
    );
  }

  Widget _buildTabsContent(TabsState state) {
    final tabsWithTwin = tabsWithTwinTitle(state.tabs);
    // בפריים הראשון עוד אין מדידה; אומדן לפי רוחב המסך, מתוקן בפריים הבא.
    final available = _tabsAreaWidth ?? MediaQuery.sizeOf(context).width;
    _lastComputedTabWidths = _computeTabWidths(available, state.tabs.length);
    // בזמן סגירה רצופה (העכבר מעל השורה) הרוחב קפוא כדי שה-X של הטאב הבא יישאר
    // תחת הסמן; אחרת מתחלקים בשווה במקום הפנוי.
    final tabWidths = _pinnedTabWidths ?? _lastComputedTabWidths!;

    // אותה גרירה מסדרת כרטיסיות ומוציאה אותן לחלונית קריאה.
    final tabStrip = buildTabsReadingTabStrip(
      context,
      state: state,
      crossWindowDrag: _crossWindowDrag,
      widths: [
        for (var i = 0; i < state.tabs.length; i++)
          i == state.currentTabIndex
              ? tabWidths.selected
              : tabWidths.unselected,
      ],
      // גרירה אינה בוחרת כרטיסיה: התצוגה נשארת על הספר שהמשתמש קורא, גם
      // כשהכרטיסיה הנגררת עוברת מעל כרטיסיות אחרות (#7690).
      onTabGestureClaimed: () => _pendingTabSelection = null,
      // סימון שטח הטאב ל-hit-test, כדי שה-double-tap-to-maximize שבמסגרת
      // ידלג עליו (ראה _EmptyAreaDoubleTapRecognizer).
      // הריחוף משנה רק את הכרטיסיה ואת המפריד של השכנה שאחריה, ולכן רק הן
      // נבנות מחדש ולא השורה כולה.
      tabBuilder: (tab, index, tabWidth) => _HoverSelector(
        _hoveredTab,
        (h) => (
          identical(h, tab),
          index > 0 && identical(h, state.tabs[index - 1]),
        ),
        _tabItemInputs(state, tab, index, tabWidth, tabsWithTwin),
        (contentKey) => MetaData(
          metaData: _kTabHitMarker,
          behavior: HitTestBehavior.opaque,
          child: SizedBox(
            width: tabWidth,
            child: _buildTab(
              context,
              tab,
              index,
              state,
              tabWidth,
              contentKey: contentKey,
              showLocationInTitle: tabsWithTwin.contains(tab),
            ),
          ),
        ),
      ),
    );

    // מחליף את DragToMoveArea: גרירת חלון (onPanStart) ו-maximize/restore
    // (לחיצה כפולה) פעילים רק על האזור הריק שבשורת הטאבים. מזהה הלחיצה הכפולה
    // דוחה מצביעים שמעל טאב כבר ב-isPointerAllowed — אחרת הוא מחזיק את
    // ה-gesture arena ומעכב את כפתור ה-X של הטאב ב~300ms.
    // ה-MouseRegion משחרר את קפיאת הרוחב כשהעכבר עוזב את השורה.
    return MouseRegion(
      onEnter: (_) => _pointerInsideTabStrip = true,
      onExit: (_) {
        _pointerInsideTabStrip = false;
        if (_pinnedTabWidths != null) {
          setState(() => _pinnedTabWidths = null);
        }
      },
      child: GestureDetector(
        behavior: HitTestBehavior.translucent,
        // גרירה על טאב מסדרת אותו (reorder); רק גרירה על האזור הריק גוררת חלון.
        onPanStart: (details) {
          if (!DeviceChrome.hasWindowCaption) return;
          if (_hitTestTab(context, details.globalPosition)) return;
          // ⚠️ ב-Windows זהו no-op במסך מלא — `window_manager.startDragging`
          // יוצא מוקדם כש-`isFullScreen()` מחזיר true. גרירת החלון מסרגל
          // הכותרת פשוט לא תקרה שם, וזו התנהגות הספרייה ולא באג כאן.
          AppWindowScope.controllerOf(context).startDragging();
        },
        child: RawGestureDetector(
          behavior: HitTestBehavior.translucent,
          gestures: {
            _EmptyAreaDoubleTapRecognizer:
                GestureRecognizerFactoryWithHandlers<
                  _EmptyAreaDoubleTapRecognizer
                >(() => _EmptyAreaDoubleTapRecognizer(debugOwner: this), (
                  recognizer,
                ) {
                  recognizer.isPointerOnTab = (position) =>
                      _hitTestTab(context, position);
                  recognizer.onDoubleTap = _onTabsAreaDoubleTap;
                }),
          },
          child: Stack(
            fit: StackFit.passthrough,
            children: [
              Positioned.fill(child: _buildTabStripDragAreaAboveDialogs()),
              KeyedSubtree(
                key: TourTargetKeys.of(context).readingTabs,
                child: KeyedSubtree(key: _tabStripKey, child: tabStrip),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// קלטי הכרטיסיה, כולל שדות שמשתנים במקום; הריחוף נבדק ב-[_HoverSelector].
  /// ערכי ההקשר מתעדכנים דרך [_dependencyGeneration].
  Object _tabItemInputs(
    TabsState state,
    OpenedTab tab,
    int index,
    double tabWidth,
    Set<OpenedTab> tabsWithTwin,
  ) => (
    tab,
    index,
    tabWidth,
    index == state.currentTabIndex,
    index > 0 ? state.tabs[index - 1] : null,
    index > 0 && index - 1 == state.currentTabIndex,
    state.selectedTabs.contains(tab),
    tabsWithTwin.contains(tab),
    tab.title,
    tabTooltipOf(tab),
    tab.isPinned,
    tab is ToolTab ? context.read<PluginSystemBloc>().state : null,
    Settings.getValue<String>('key-shortcut-close-tab'),
    _dependencyGeneration,
  );

  /// גרירת החלון והגדלה בלחיצה כפולה מהאזור הריק שברצועה גם כשדיאלוג פתוח
  /// (DD-16). מאחורי הרצועה, ופעיל רק מעל דיאלוג: בלי דיאלוג הרצועה מטפלת
  /// בזה בעצמה, למעלה. הכרטיסיות עצמן לא נכללות, והן נשארות חסומות מאחורי
  /// הדיאלוג. לחיצה פשוטה כאן מגיעה לשכבת ההחשכה (isDragArea).
  Widget _buildTabStripDragAreaAboveDialogs() {
    return WindowCaptionRegion(
      isDragArea: true,
      onlyAboveDialogs: true,
      child: GestureDetector(
        behavior: HitTestBehavior.translucent,
        dragStartBehavior: DragStartBehavior.down,
        onPanStart: (details) {
          if (!DeviceChrome.hasWindowCaption) return;
          if (_isOverTabBehindDialog(details.globalPosition)) return;
          AppWindowScope.controllerOf(context).startDragging();
        },
        child: RawGestureDetector(
          behavior: HitTestBehavior.translucent,
          gestures: {
            _EmptyAreaDoubleTapRecognizer:
                GestureRecognizerFactoryWithHandlers<
                  _EmptyAreaDoubleTapRecognizer
                >(() => _EmptyAreaDoubleTapRecognizer(debugOwner: this), (
                  recognizer,
                ) {
                  recognizer.isPointerOnTab = _isOverTabBehindDialog;
                  recognizer.onDoubleTap = _onTabsAreaDoubleTap;
                }),
          },
          child: const SizedBox.expand(),
        ),
      ),
    );
  }

  /// האם הנקודה מעל כרטיסיה, כשדיאלוג פתוח. בדיקת הפגיעה הרגילה נעצרת
  /// בשכבת ההחשכה, ולכן הרצועה נבדקת ישירות.
  bool _isOverTabBehindDialog(Offset globalPosition) {
    final strip = _tabStripKey.currentContext?.findRenderObject();
    if (strip is! RenderBox || !strip.attached || !strip.hasSize) return false;
    final result = BoxHitTestResult();
    strip.hitTest(result, position: strip.globalToLocal(globalPosition));
    return result.path
        .map((entry) => entry.target)
        .whereType<RenderMetaData>()
        .any((target) => target.metaData == _kTabHitMarker);
  }

  Widget _buildOpenLibraryButton(BuildContext context) {
    return AppIconButton(
      size: AppIconButtonSize.small,
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      icon: const Icon(FluentIcons.add_24_regular),
      tooltip: context.settingsText('כרטיסייה חדשה'),
      onPressed: () => PluginNewTabPageRegistry.instance.open(
        windowKeys: AppWindowKeys.of(context),
        viewId: View.of(context).viewId,
      ),
    );
  }

  Widget _buildReadingSettingsButton(BuildContext context) {
    final settings = AppIconButton(
      key: TourTargetKeys.of(context).readingSettingsButton,
      size: AppIconButtonSize.small,
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      icon: Icon(
        widget.isReadingSettingsPanelOpen
            ? FluentIcons.settings_24_filled
            : FluentIcons.settings_24_regular,
      ),
      tooltip: context.settingsText('הגדרות תצוגת הספרים'),
      onPressed: widget.onReadingSettingsPressed ?? showReadingSettingsDialog,
    );
    final fullscreen = _buildMobileFullscreenButton(context);
    // אזור הגרירה מאחורי הכפתורים, כמו ב-_buildActionButtons: כשהוא עוטף
    // אותם, מזהה הלחיצה הכפולה שלו מעכב כל לחיצה בודדת ב-300ms.
    return Stack(
      alignment: Alignment.center,
      children: [
        const Positioned.fill(
          child: AppDragToMoveArea(
            aboveDialogs: false,
            child: SizedBox.expand(),
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4.0),
          child: fullscreen == null
              ? settings
              : Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [settings, fullscreen],
                ),
        ),
      ],
    );
  }

  /// בטלפון: כניסה למסך מלא בפינה, משמאל ל"הגדרות תצוגת הספרים", כשיש
  /// בשורה מקום ([mobileFullscreenInTitleBar]). במחשב הכפתור ליד כפתורי
  /// החלון ([_buildFullscreenCaptionButton]).
  Widget? _buildMobileFullscreenButton(BuildContext context) {
    if (!mobileFullscreenInTitleBar(context)) return null;
    if (context.select((WindowFullscreenCubit cubit) => cubit.state)) {
      return null;
    }
    if (!FullscreenHelper.isAllowedInContext(context)) return null;
    return AppIconButton(
      size: AppIconButtonSize.small,
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      icon: const Icon(FluentIcons.full_screen_maximize_24_regular),
      tooltip: context.settingsText('מסך מלא'),
      onPressed: () => FullscreenHelper.toggleFullscreen(context, true),
    );
  }

  /// טלפון לאורך: הכרטיסיות, חיפוש הכרטיסיות ו"עוד" בשורה אחת. ב"עוד":
  /// היסטוריה, סימניות, שולחנות עבודה, הגדרות התצוגה ומסך מלא, שבמחשב
  /// ובחלון רחב יושבים בשורת הכותרת עצמה.
  Widget _buildPhoneChromeRow(BuildContext context, bool useReaderStyle) {
    final regionBorder = AppSurfaces.regionBorder(context);
    return Container(
      height: _topBarHeight,
      decoration: BoxDecoration(
        color: useReaderStyle
            ? AppSurfaces.readerBackground(context)
            : AppSurfaces.panelBackground(context),
        border: useReaderStyle && regionBorder == null
            ? null
            : Border(
                bottom: BorderSide(
                  color:
                      regionBorder ??
                      AppSurfaces.subtleDivider(Theme.of(context).colorScheme),
                ),
              ),
      ),
      child: Row(
        children: [
          Expanded(
            child: BlocBuilder<TabsBloc, TabsState>(
              buildWhen: TabsState.changedBesidesActivePane,
              builder: (context, state) => state.hasOpenTabs
                  ? _buildScrollableTabsArea(state)
                  : Center(
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(
                          context.settingsText('עיון'),
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                      ),
                    ),
            ),
          ),
          const TabSearchButton(
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          ),
          if (!kIsWeb && Platform.isAndroid) const AndroidUpdateIndicator(),
          _buildPhoneMoreMenu(context),
        ],
      ),
    );
  }

  Widget _buildPhoneMoreMenu(BuildContext context) {
    final canEnterFullscreen =
        FullscreenHelper.isAllowedInContext(context) &&
        !context.select((WindowFullscreenCubit cubit) => cubit.state);
    return AppPopupMenuButton<VoidCallback>(
      // הסיור מצביע על הגדרות התצוגה, שבטלפון נמצאות כאן.
      key: TourTargetKeys.of(context).readingSettingsButton,
      iconData: FluentIcons.more_vertical_24_regular,
      tooltip: context.settingsText('עוד פעולות'),
      entries: [
        AppMenuEntry(
          value: () => _showHistoryDialog(context),
          label: context.settingsText('היסטוריה'),
          icon: FluentIcons.history_24_regular,
        ),
        AppMenuEntry(
          value: () => _showBookmarksDialog(context),
          label: context.settingsText('סימניות'),
          icon: FluentIcons.bookmark_24_regular,
        ),
        AppMenuEntry(
          value: () => _showSaveWorkspaceDialog(context),
          label: context.settingsText('החלף שולחן עבודה'),
          icon: OtzariaIcons.window_overlap_24_regular,
        ),
        AppMenuEntry(
          value: widget.onReadingSettingsPressed ?? showReadingSettingsDialog,
          label: context.settingsText('הגדרות תצוגת הספרים'),
          icon: FluentIcons.settings_24_regular,
        ),
        if (canEnterFullscreen)
          AppMenuEntry(
            value: () => FullscreenHelper.toggleFullscreen(context, true),
            label: context.settingsText('מסך מלא'),
            icon: FluentIcons.full_screen_maximize_24_regular,
          ),
      ],
      onSelected: (action) => action(),
    );
  }

  Widget _buildNarrowTabsRow(BuildContext context) {
    return BlocBuilder<TabsBloc, TabsState>(
      buildWhen: TabsState.changedBesidesActivePane,
      builder: (context, state) {
        if (!state.hasOpenTabs) return const SizedBox.shrink();
        return Container(
          color: AppSurfaces.readerBackground(context),
          height: _topBarHeight,
          child: Row(
            children: [
              Expanded(child: _buildScrollableTabsArea(state)),
            ],
          ),
        );
      },
    );
  }

  // --- Helper Methods ---

  bool _toggleFlyout(BuildContext context, TitleBarFlyoutKind kind) =>
      TitleBarFlyoutController.instance.toggle(
        kind,
        windowKeys: AppWindowKeys.of(context),
      );

  void _showHistoryDialog(BuildContext context) {
    if (_toggleFlyout(context, TitleBarFlyoutKind.history)) return;
    showDialogUntilTornDown(
      context: context,
      builder: (context) => const HistoryDialog(),
    );
  }

  void _showBookmarksDialog(BuildContext context) {
    if (_toggleFlyout(context, TitleBarFlyoutKind.bookmarks)) return;
    showDialogUntilTornDown(
      context: context,
      builder: (context) => const BookmarksDialog(),
    );
  }

  void _showSaveWorkspaceDialog(BuildContext context) {
    context.read<HistoryBloc>().add(FlushHistory());
    if (_toggleFlyout(context, TitleBarFlyoutKind.workspaces)) return;
    showDialogUntilTornDown(
      context: context,
      builder: (context) => const WorkspaceSwitcherDialog(),
    );
  }

  Widget _buildFullscreenCaptionButton(
    BuildContext context,
    bool isFullscreen,
  ) {
    // הכפתור מוצג רק בהקשר שמתיר מסך מלא (עיון/כלים).
    if (!FullscreenHelper.isAllowedInContext(context)) {
      return const SizedBox.shrink();
    }
    return AppCaptionIconButton(
      brightness: Theme.of(context).brightness,
      tooltip: context.settingsText(isFullscreen ? 'צא ממסך מלא' : 'מסך מלא'),
      icon: isFullscreen
          ? FluentIcons.full_screen_minimize_24_regular
          : FluentIcons.full_screen_maximize_24_regular,
      onPressed: () async {
        final newFullscreenState = !isFullscreen;
        await FullscreenHelper.toggleFullscreen(context, newFullscreenState);
      },
    );
  }

  /// מציג אייקון הצמדה רק כשהכרטיסיה מוצמדת
  Widget _buildPinIconInline(
    BuildContext context,
    OpenedTab tab, {
    required ({double start, double end}) gaps,
  }) {
    if (!tab.isPinned) return const SizedBox.shrink();
    return Padding(
      padding: EdgeInsetsDirectional.only(start: gaps.start, end: gaps.end),
      child: TabPinButton(
        tooltip: context.settingsText('בטל הצמדה'),
        onPressed: () => context.read<TabsBloc>().add(TogglePinTab(tab)),
      ),
    );
  }

  void closeTab(OpenedTab tab, BuildContext context) {
    // סגירת טאב שנכלל בבחירה מרובה סוגרת את כל הקבוצה יחד.
    final selectedTabs = context.read<TabsBloc>().state.selectedTabs;
    if (selectedTabs.length > 1 && selectedTabs.contains(tab)) {
      closeSelectedTabs(context);
      return;
    }
    // קופאים את רוחב הטאבים כל עוד העכבר מעל השורה, כדי שה-X של הטאב הבא יישאר
    // תחת הסמן; ממשיכים מהקפוא ולא מהמחושב, שכבר רחב יותר. השחרור ביציאת העכבר.
    if (_pointerInsideTabStrip && _lastComputedTabWidths != null) {
      final widths = _pinnedTabWidths ?? _lastComputedTabWidths!;
      final tabs = context.read<TabsBloc>().state.tabs;
      // בסגירת האחרונה אין טאב שיזוז למקומה: מרחיבים את הנותרים לאותו רוחב
      // כולל, כדי שה-X של החדשה-אחרונה יגיע תחת הסמן (כמו כרום).
      _pinnedTabWidths = tabs.length > 1 && identical(tabs.last, tab)
          ? _computeTabWidths(
              widths.selected + widths.unselected * (tabs.length - 1),
              tabs.length - 1,
            )
          : widths;
    }
    closeTabWithHistory(context, tab);
  }

  /// סוגר חלונית אחת מלשונית מפוצלת; אחותה נשארת ככרטיסייה רגילה במקומה.
  void closePane(OpenedTab pane, BuildContext context) =>
      closePaneWithHistory(context, pane);

  /// החלונית שהחצי שלה בלשונית נמצא מתחת ל-[dx] (קואורדינטה מקומית, LTR).
  OpenedTab _paneAtDx(
    BuildContext context,
    CombinedTab tab,
    double dx,
    double tabWidth,
  ) {
    final inFirstHalf = Directionality.of(context) == TextDirection.rtl
        ? dx >= tabWidth / 2
        : dx < tabWidth / 2;
    return inFirstHalf ? tab.rightTab : tab.leftTab;
  }

  /// סוגר את כל הכרטיסיות שבבחירה המרובה בפעולה אחת.
  void closeSelectedTabs(BuildContext context) {
    if (_pointerInsideTabStrip && _lastComputedTabWidths != null) {
      _pinnedTabWidths ??= _lastComputedTabWidths;
    }
    closeSelectedTabsWithHistory(context);
  }

  /// רקע הכרטיסיה: סימון בחירה מרובה, ואחריו הכרטיסיה הפעילה.
  CustomPainter? _tabBackgroundPainter(
    BuildContext context,
    OpenedTab tab,
    TabsState state, {
    required bool isSelected,
  }) {
    final inSelection = state.selectedTabs.contains(tab);
    final color = TabStateColors.background(
      context,
      selected: isSelected,
      inSelection: inSelection,
    );
    if (color == null) return null;
    return TabBackgroundPainter(
      color,
      bodyHeight: _tabBodyHeight,
      borderColor: TabStateColors.border(context, inSelection: inSelection),
      // "לבן" (#2850): הפעילה מוקפת בקו האזורים, שממשיך את הקו של השורה.
      flareOutline: isSelected && !inSelection
          ? AppSurfaces.regionBorder(context)
          : null,
    );
  }

  /// מפריד מוצג רק כשאין הבלטה משני צדיו: הכרטיסיה הפעילה והכרטיסיה שבריחוף
  /// נצבעות, ופס צמוד להן היה חוצה את ההבלטה.
  ///
  /// המפריד של הכרטיסיה הראשונה מפריד אותה מלחצני הפעולה שלפניה.
  bool _showLeadingDivider(TabsState state, int index) {
    bool emphasized(int i) =>
        i == state.currentTabIndex ||
        identical(_hoveredTab.value, state.tabs[i]);
    if (index == 0) return !emphasized(0);
    return !emphasized(index) && !emphasized(index - 1);
  }

  /// הצללת הריחוף, שמצוירת מעל הרקע.
  CustomPainter? _tabHoverPainter(
    BuildContext context, {
    required bool isHovered,
    required bool isSelected,
  }) {
    final color = TabStateColors.hover(
      context,
      hovered: isHovered,
      selected: isSelected,
    );
    return color == null
        ? null
        : TabBackgroundPainter(color, bodyHeight: _tabBodyHeight);
  }

  /// כרטיסיה שהצטמצמה מתחת ל-[_kTabContentMinWidth]. כל שכבות האינטראקציה
  /// נשמרות; רק התוכן — שאין לו כאן ולו פיקסל אחד — אינו נבנה.
  Widget _buildNarrowTab(
    BuildContext context,
    OpenedTab tab,
    int index,
    TabsState state,
    double tabWidth,
  ) {
    final isSelected = index == state.currentTabIndex;
    final showLeadingDivider = _showLeadingDivider(state, index);
    final isTabHovered = identical(_hoveredTab.value, tab);
    final hoverCloseSlots = isTabHovered
        ? _hoverCloseSlots(tab, index, tabWidth, selected: isSelected)
        : const <_HoverCloseSlot>[];

    return _wrapWithTabPointer(
      context,
      tab,
      index,
      state,
      tabWidth: tabWidth,
      child: AppContextMenuRegion(
        menuBuilder: (menuCtx, _) => _buildTabContextMenuEntries(
          menuCtx,
          tab,
          context.read<TabsBloc>().state,
        ),
        child: _tabHoverRegion(
          context,
          tab,
          index,
          tabWidth,
          // אין כאן כותרת כלל, ולכן ה-tooltip הוא הדרך היחידה לזהות את
          // הכרטיסיה — ומוצג בכל שטחה.
          child: Tooltip(
            message: tabTooltipOf(tab),
            child: Stack(
              children: [
                Row(
                  children: [
                    Container(
                      // ברוחב שברירי המפריד עצמו רחב מהכרטיסיה כולה, וקו קבוע
                      // של 1 היה גולש ממנה.
                      width: math.min(1.0, tabWidth),
                      height: 24,
                      margin: const EdgeInsets.only(top: 6, bottom: 6),
                      color: showLeadingDivider
                          ? Theme.of(context).colorScheme.outlineVariant
                          : null,
                    ),
                    Expanded(
                      // ⚠️ גובה **הסרגל** ולא גובה הכרטיסיה — ראו
                      // [_topBarHeight]. הצייר ממרכז את הכרטיסיה בתוכו.
                      child: SizedBox(
                        height: _topBarHeight,
                        child: Padding(
                          padding: EdgeInsetsDirectional.only(
                            end: 3,
                            start: index == 0 ? 0 : 3,
                          ),
                          // הגובה מפורש: ל-CustomPaint ללא ילד אין גודל טבעי,
                          // והוא היה מתכווץ לאפס — גם הציור וגם שטח הלחיצה.
                          child: CustomPaint(
                            size: Size.fromHeight(_topBarHeight),
                            painter: _tabBackgroundPainter(
                              context,
                              tab,
                              state,
                              isSelected: isSelected,
                            ),
                            foregroundPainter: _tabHoverPainter(
                              context,
                              isHovered: isTabHovered,
                              isSelected: isSelected,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
                ..._hoverCloseButtons(context, tab, hoverCloseSlots),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildTab(
    BuildContext context,
    OpenedTab tab,
    int index,
    TabsState state,
    double tabWidth, {
    required Key contentKey,
    required bool showLocationInTitle,
  }) {
    if (tabWidth < _kTabContentMinWidth) {
      return _buildNarrowTab(context, tab, index, state, tabWidth);
    }

    final isSelected = index == state.currentTabIndex;
    final closeTabShortcut =
        Settings.getValue<String>('key-shortcut-close-tab') ?? 'ctrl+w';
    final closeTabLabel = context.settingsText('סגור כרטיסייה');
    // קיצור הסגירה פועל רק על הכרטיסיה הפעילה.
    final closeTabTooltip = isSelected
        ? '$closeTabLabel '
              '(${ShortcutHelper.formatShortcutForDisplay(closeTabShortcut)})'
        : closeTabLabel;

    final isTabHovered = identical(_hoveredTab.value, tab);
    final showLeadingDivider = _showLeadingDivider(state, index);
    // הציור נשמר בלי ללכוד מצב שמפנה גם לכרטיסיות שכבר נסגרו.
    final backgroundPainter = _tabBackgroundPainter(
      context,
      tab,
      state,
      isSelected: isSelected,
    );

    Widget fadedTitle(String title) => buildFadedTabTitle(context, title);

    // X של חצי לשונית — סוגר רק את החלונית שלו, בסגנון ה-X של לשונית רגילה.
    Widget paneCloseButton(OpenedTab pane, double extent) => _tabCloseButton(
      tooltip: context.settingsText('סגור חלונית'),
      width: extent,
      onPressed: () => closePane(pane, context),
    );

    Widget buildTabContent(
      String displayTitle, {
      String? titleLocation,
      required double paneCloseExtent,
      bool showPaneClose = false,
    }) {
      if (tab is CombinedTab) {
        // כל חלונית מפוצלת מציגה את תחילת שמה בחלק שווה מרוחב הטאב.
        // פסים מפרידים מוצגים רק כשיש להם מקום.
        final panes = leafPanes(tab);
        final showDividers = tabWidth >= _kTabIconMinWidth * (panes.length - 1);
        return Row(
          children: [
            for (var i = 0; i < panes.length; i++) ...[
              if (i > 0 && showDividers)
                Container(
                  width: 2,
                  height: 14,
                  margin: const EdgeInsets.symmetric(horizontal: 5),
                  color: Theme.of(context).colorScheme.outline,
                ),
              Expanded(child: fadedTitle(panes[i].title)),
              if (showPaneClose) paneCloseButton(panes[i], paneCloseExtent),
            ],
          ],
        );
      }

      return buildFadedTabTitle(
        context,
        displayTitle,
        location: titleLocation,
        bookTitle: !showLocationInTitle && tab is! SearchingTab
            ? tab.title
            : null,
      );
    }

    Widget buildTabAppearance(
      String displayTitle,
      String tooltipMessage, [
      String? titleLocation,
    ]) {
      final colorScheme = Theme.of(context).colorScheme;

      final pads = _tabPads(tabWidth);
      final outerPad = pads.outer;
      final innerPad = pads.inner;
      final pinGaps = _tabPinGaps(pads.scale);
      final pinExtent = TabPinButton.extent + pinGaps.start + pinGaps.end;

      // הכותרת תמיד ב-Expanded ומתכווצת לאפס בעת הצורך.
      final contentWidth = _tabContentWidth(
        tabWidth,
        index,
        selected: isSelected,
      );
      // בלשונית מפוצלת כל חצי מקבל X משלו במקום X יחיד ללשונית.
      final isCombined = tab is CombinedTab;
      final closeVisibleByState =
          tabWidth >= _kTabCloseHideBelowWidth || isSelected;
      // ה-X מצטמצם עם הכרטיסיה במקום להיעלם, כדי שבטאב הנבחר הוא יהיה שם
      // תמיד; הוא מוסתר רק כשאין מקום לאייקון עצמו.
      double closeExtentBeside(double width) => (width * _kTabCloseMaxShare)
          .clamp(_kTabCloseMinExtent, _kTabCloseExtent);
      final paneWidth = contentWidth / 2;
      final closeExtent = closeExtentBeside(contentWidth);
      final paneCloseExtent = closeExtentBeside(paneWidth);
      final showClose =
          !isCombined &&
          closeVisibleByState &&
          contentWidth >= _kTabCloseMinExtent;
      final showPaneClose =
          isCombined && closeVisibleByState && paneWidth >= _kTabCloseMinExtent;
      final hoverCloseSlots = isTabHovered
          ? _hoverCloseSlots(tab, index, tabWidth, selected: isSelected)
          : const <_HoverCloseSlot>[];
      final closeBudget = showClose
          ? closeExtent
          : (showPaneClose ? 2 * paneCloseExtent : 0);
      final showPin = tab.isPinned && (contentWidth - closeBudget) >= pinExtent;
      // אייקון ליד שם הטאב — רק כשהטאב רחב (אותו סף כמו מפריד ה-CombinedTab).
      final showPdfIcon = tab is PdfBookTab && tabWidth >= _kTabIconMinWidth;
      // כרטיסיית חיפוש מזוהה באייקון בכל רוחב שבו הוא נכנס; שאר האייקונים
      // רק ברוחב מלא. התקציב שומר מקום ל-X גם כשהוא מוסתר, כדי שהאייקון לא
      // יופיע ויעלם עם הריחוף.
      final stableCloseBudget = isCombined
          ? (paneWidth >= _kTabCloseMinExtent ? 2 * paneCloseExtent : 0.0)
          : (contentWidth >= _kTabCloseMinExtent ? closeExtent : 0.0);
      final leadingIconFits =
          contentWidth -
              stableCloseBudget -
              (tab.isPinned && contentWidth - stableCloseBudget >= pinExtent
                  ? pinExtent
                  : 0) >=
          _kTabLeadingIconExtent;
      final contentIconData =
          (tabWidth >= _kTabIconMinWidth || tab is SearchingTab) &&
              leadingIconFits
          ? tabContentIconData(tab)
          : null;
      // אייקון החיפוש מחליף את המילה "חיפוש:" רק כשהוא מוצג.
      final shownTitle = contentIconData == null
          ? displayTitle
          : tabTitleBesideContentIcon(tab, displayTitle);
      final toolIcon = tab is ToolTab && tabWidth >= _kTabIconMinWidth
          ? buildToolTabLeadingIcon(
              tab.toolId,
              color: colorScheme.onSurface,
              pluginState: context.read<PluginSystemBloc>().state,
            )
          : null;

      final titleStyle = TextStyle(
        color: colorScheme.onSurface,
        fontWeight: isSelected ? FontWeight.w600 : FontWeight.normal,
        fontSize: 14,
      );
      // הרוחב שבו הכותרת מרונדרת בפועל — לפיו נקבע אם היא נחתכה, וה-tooltip
      // עוטף בזכותו את כל הכרטיסיה במקום את הכותרת בלבד.
      final titleWidth = math.max(
        0.0,
        contentWidth -
            closeBudget -
            (showPin ? pinExtent : 0) -
            (showPdfIcon || toolIcon != null || contentIconData != null
                ? _kTabLeadingIconExtent
                : 0),
      );

      final tabRow = Row(
        children: [
          // מקום המפריד שמור גם כשאינו נצבע: הסתרתו הייתה מזיזה את תוכן
          // הכרטיסיה בפיקסל בכל ריחוף.
          Container(
            width: 1,
            height: 24,
            margin: const EdgeInsets.only(top: 6, bottom: 6),
            color: showLeadingDivider ? colorScheme.outlineVariant : null,
          ),
          // הטאב ממלא את הרוחב הקבוע שמכתיב ה-SizedBox; הכותרת ב-Expanded כדי
          // שתתכווץ ותטושטש לקראת הסוף. ה-X/נעץ מוצגים רק אם נשאר להם מקום.
          Expanded(
            // ⚠️ גובה **הסרגל** ולא גובה הכרטיסיה, והצייר ממרכז בתוכו.
            // ראו [_topBarHeight]: ציור שיוצא מגבולות ה-widget נחתך
            // ברצועה ברגע שהיא גולשת, וזה היה הקו הבהיר ה"לפעמים".
            child: SizedBox(
              height: _topBarHeight,
              child: Padding(
                padding: EdgeInsetsDirectional.only(
                  end: outerPad,
                  start: index == 0 ? 0 : outerPad,
                ),
                child: CustomPaint(
                  // טאב בבחירה מרובה נצבע ב-secondaryContainer כדי לסמן שהוא
                  // חלק מהקבוצה שתיסגר יחד.
                  painter: backgroundPainter,
                  foregroundPainter: _tabHoverPainter(
                    context,
                    isHovered: isTabHovered,
                    isSelected: isSelected,
                  ),
                  // התוכן נשאר בגובה הכרטיסיה וממורכז, כדי שהגבהת ה-widget
                  // לא תזיז את הכותרת והאייקונים.
                  child: _maskUnderHoverClose(
                    hoverCloseSlots,
                    endInset: outerPad,
                    child: Center(
                      key: contentKey,
                      child: SizedBox(
                        height: _tabBodyHeight,
                        child: Tab(
                          child: Padding(
                            padding: EdgeInsets.symmetric(horizontal: innerPad),
                            child: DefaultTextStyle(
                              style: titleStyle,
                              child: Row(
                                crossAxisAlignment: CrossAxisAlignment.center,
                                children: [
                                  if (isSelected) const SizedBox(width: 4),
                                  if (showPin)
                                    _buildPinIconInline(
                                      context,
                                      tab,
                                      gaps: pinGaps,
                                    ),
                                  if (showPdfIcon)
                                    Padding(
                                      padding: const EdgeInsetsDirectional.only(
                                        end: 4,
                                      ),
                                      child: Icon(
                                        OtzariaIcons.document_pdf_24_regular,
                                        size: 14,
                                        color: colorScheme.onSurface,
                                      ),
                                    ),
                                  if (contentIconData != null)
                                    Padding(
                                      padding: const EdgeInsetsDirectional.only(
                                        end: 4,
                                      ),
                                      child: tab is SearchingTab
                                          ? SearchTabLeading(
                                              tab: tab,
                                              size: 14,
                                              color: colorScheme.onSurface,
                                            )
                                          : Icon(
                                              contentIconData,
                                              size: 14,
                                              color: colorScheme.onSurface,
                                            ),
                                    ),
                                  if (toolIcon != null)
                                    Padding(
                                      padding: const EdgeInsetsDirectional.only(
                                        end: 4,
                                      ),
                                      child: toolIcon,
                                    ),
                                  Expanded(
                                    child: buildTabContent(
                                      shownTitle,
                                      titleLocation: titleLocation,
                                      paneCloseExtent: paneCloseExtent,
                                      showPaneClose: showPaneClose,
                                    ),
                                  ),
                                  if (showClose)
                                    _tabCloseButton(
                                      tooltip: closeTabTooltip,
                                      width: closeExtent,
                                      onPressed: () => closeTab(tab, context),
                                    ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      );

      // ה-tooltip עוטף את הכרטיסיה כולה ולא את הכותרת בלבד, כדי שיופיע בריחוף
      // בכל שטחה — גם כשהכותרת מצטמצמת לאפס בכרטיסיה צרה.
      return TabTitleTooltip(
        message: tooltipMessage,
        title: shownTitle,
        titleWidth: titleWidth,
        titleStyle: titleStyle,
        alwaysShow: isCombined,
        // ה-X שבריחוף מעל השורה ולא בתוכה, כדי שהכותרת לא תזוז כשהוא מופיע.
        child: Stack(
          children: [
            tabRow,
            ..._hoverCloseButtons(context, tab, hoverCloseSlots),
          ],
        ),
      );
    }

    Widget buildLiveTabAppearance() => LiveTabTitleBuilder(
      tab: tab,
      builder: (_, displayTitle, tooltipMessage, titleLocation) =>
          buildTabAppearance(displayTitle, tooltipMessage, titleLocation),
    );

    return _wrapWithTabPointer(
      context,
      tab,
      index,
      state,
      tabWidth: tabWidth,
      child: AppContextMenuRegion(
        menuBuilder: (menuCtx, _) => _buildTabContextMenuEntries(
          menuCtx,
          tab,
          context.read<TabsBloc>().state,
        ),
        child: _tabHoverRegion(
          context,
          tab,
          index,
          tabWidth,
          child: buildLiveTabAppearance(),
        ),
      ),
    );
  }

  /// ריחוף על כרטיסיה: מסמן אותה כמרוחפת ומנהל את ה-X שבריחוף.
  Widget _tabHoverRegion(
    BuildContext context,
    OpenedTab tab,
    int index,
    double tabWidth, {
    required Widget child,
  }) {
    return MouseRegion(
      onEnter: (event) {
        // סמן שנכנס היישר למקום ה-X אינו מקבל אותו מתחתיו: לחיצה שם בוחרת.
        // ה-X מופיע כשהסמן זז ממקומו, ואז נשאר במקום. אחרי סגירה ב-X הבאה
        // נכנסת מתחת לסמן העומד, וה-X שלה מוצג מיד (סגירה רצופה).
        _hoverCloseHeld.value =
            !_atClosePress(event.position) &&
            _onHoverClose(context, tab, index, tabWidth, event);
        _setHoveredTab(tab);
      },
      onHover: (event) {
        _closePressPosition = null;
        if (_hoverCloseHeld.value &&
            !_onHoverClose(context, tab, index, tabWidth, event)) {
          _hoverCloseHeld.value = false;
        }
      },
      onExit: (_) => _clearHoveredTab(tab),
      child: child,
    );
  }

  /// ה-X שבריחוף, מעל שורת הכרטיסיה ולא בתוכה — כדי שהכותרת לא תזוז.
  List<Widget> _hoverCloseButtons(
    BuildContext context,
    OpenedTab tab,
    List<_HoverCloseSlot> slots,
  ) => [
    for (final slot in slots)
      PositionedDirectional(
        end: slot.end,
        top: 0,
        bottom: 0,
        child: Center(
          child: ValueListenableBuilder<bool>(
            valueListenable: _hoverCloseHeld,
            builder: (_, held, _) => held
                ? const SizedBox.shrink()
                : slot.pane == null
                // ה-X שבריחוף מוצג רק בכרטיסיה שאינה פעילה, ולכן בלי הקיצור.
                ? _tabCloseButton(
                    tooltip: context.settingsText('סגור כרטיסייה'),
                    width: slot.width,
                    onPressed: () => closeTab(tab, context),
                  )
                : _tabCloseButton(
                    tooltip: context.settingsText('סגור חלונית'),
                    width: slot.width,
                    onPressed: () => closePane(slot.pane!, context),
                  ),
          ),
        ),
      ),
  ];

  void _setHoveredTab(OpenedTab tab) => _hoveredTab.value = tab;

  /// ה-X שמופיעים בריחוף על כרטיסיה צרה שאינה נבחרת (בלשונית מפוצלת — X לכל
  /// חלונית). כל X עומד כמה שיותר בתוך הכרטיסיה, בסוף התוכן שלו, ונדחק לעבר
  /// הקצה רק כמה שצריך כדי להשאיר לפניו [_kTabHoverCloseMinSelectWidth] לבחירה.
  /// בכרטיסיה הזעירה ביותר הוא בצד, בקצה הכרטיסיה, ומצטמצם כך שחצי מהחלונית
  /// נשאר לבחירה. ה-X של חלונית שאינה האחרונה אינו עובר לחלונית שאחריה
  /// (issue #3797).
  List<_HoverCloseSlot> _hoverCloseSlots(
    OpenedTab tab,
    int index,
    double tabWidth, {
    required bool selected,
  }) {
    if (selected || tabWidth >= _kTabCloseHideBelowWidth) return const [];
    final pads = _tabPads(tabWidth);
    final contentEnd = pads.outer + pads.inner;
    final panes = tab is CombinedTab ? leafPanes(tab) : null;
    final count = panes?.length ?? 1;
    final paneWidth =
        math.max(0.0, _tabContentWidth(tabWidth, index, selected: false)) /
        count;
    // כל חלונית מקבלת חלק שווה מהכרטיסיה, כמו בלחיצת הגלגלת ([_paneAtDx]),
    // וה-X שלה אינו יוצא ממנו. הוא תופס לכל היותר חצי מהחלק: החצי השני נשאר
    // לבחירה, וממנו הסמן שנכנס היישר ל-X משחרר אותו. בחלק צר מדי ה-X
    // מצטמצם במקום להיעלם.
    final share = tabWidth / count;
    final width = math.min(
      (paneWidth * _kTabCloseMaxShare).clamp(
        _kTabCloseMinExtent,
        _kTabCloseExtent,
      ),
      share / 2,
    );
    if (width <= 0) return const [];
    return [
      for (var i = 0; i < count; i++)
        () {
          final outside = (count - 1 - i) * share;
          final inside = math.max(
            outside,
            contentEnd + (count - 1 - i) * paneWidth,
          );
          return (
            end: ((count - i) * share - width - _kTabHoverCloseMinSelectWidth)
                .clamp(outside, inside),
            width: width,
            pane: panes?[i],
          );
        }(),
    ];
  }

  /// האם הסמן של [event] נמצא במקום של X שמופיע בריחוף על הכרטיסיה.
  bool _onHoverClose(
    BuildContext context,
    OpenedTab tab,
    int index,
    double tabWidth,
    PointerEvent event,
  ) {
    final dx = event.localPosition.dx;
    final fromEnd = Directionality.of(context) == TextDirection.rtl
        ? dx
        : tabWidth - dx;
    return _hoverCloseSlots(
      tab,
      index,
      tabWidth,
      selected: index == context.read<TabsBloc>().state.currentTabIndex,
    ).any((s) => fromEnd >= s.end && fromEnd <= s.end + s.width);
  }

  /// מסתיר את תוכן הכרטיסיה שמתחת ל-X שבריחוף, ומעט לפניו, כדי שה-X לא
  /// יצויר על הכותרת. הכותרת עצמה לא זזה. [endInset] — המרחק מקצה הסוף של
  /// הכרטיסיה לקצה התוכן (issue #3797).
  Widget _maskUnderHoverClose(
    List<_HoverCloseSlot> slots, {
    required double endInset,
    required Widget child,
  }) {
    if (slots.isEmpty) return child;
    return ValueListenableBuilder<bool>(
      valueListenable: _hoverCloseHeld,
      child: child,
      builder: (context, held, child) {
        if (held) return child!;
        // המסכה (dstIn) לוקחת מהצבע רק את השקיפות: כל צבע אטום מתאים.
        final shown = Theme.of(context).colorScheme.onSurface;
        final direction = Directionality.of(context);
        return ShaderMask(
          key: const ValueKey('tab-hover-close-mask'),
          blendMode: BlendMode.dstIn,
          shaderCallback: (bounds) {
            const hidden = Colors.transparent;
            final stops = <double>[0], colors = <Color>[shown];
            // המרחקים נמדדים מקצה הסוף, לכן ההדרגה מהסוף להתחלה.
            for (final s in slots.reversed) {
              final from = (s.end - endInset) / bounds.width;
              final to = (s.end - endInset + s.width) / bounds.width;
              final fade = to + _kTabHoverCloseFade / bounds.width;
              for (final (stop, color) in [
                (from, shown),
                (from, hidden),
                (to, hidden),
                (fade, shown),
              ]) {
                stops.add(stop.clamp(stops.last, 1.0));
                colors.add(color);
              }
            }
            return LinearGradient(
              begin: AlignmentDirectional.centerEnd,
              end: AlignmentDirectional.centerStart,
              stops: stops,
              colors: colors,
            ).createShader(
              bounds,
              textDirection: direction,
            );
          },
          child: child,
        );
      },
    );
  }

  bool _atClosePress(Offset position) {
    final press = _closePressPosition;
    return press != null && (press - position).distance < 1;
  }

  void _clearHoveredTab(OpenedTab tab) {
    if (identical(_hoveredTab.value, tab)) _hoveredTab.value = null;
  }

  /// כפתור ה-X של כרטיסיה, או של חלונית בתוך כרטיסיה מפוצלת.
  Widget _tabCloseButton({
    required String tooltip,
    required double width,
    required VoidCallback onPressed,
  }) {
    return MetaData(
      metaData: _kTabCloseButtonHitMarker,
      child: TabCloseButton(
        tooltip: tooltip,
        size: Size(width, _kTabCloseExtent),
        // X זעיר (בכרטיסיה הצרה ביותר) אינו גולש מחוץ לכרטיסיה.
        iconSize: width < _kTabCloseMinExtent ? width : _kTabCloseIconSize,
        preferBelow: false,
        onPressed: onPressed,
      ),
    );
  }

  /// עוטף כרטיסיה בטיפול הלחיצות שלה.
  ///
  /// לחצן ראשי בוחר בשחרור. כשהגרירה זוכה בזירת המחוות, הרצועה קובעת
  /// מה לעשות לפי יעד השחרור. לחצן אמצעי סוגר וימני פותח תפריט.
  Widget _wrapWithTabPointer(
    BuildContext context,
    OpenedTab tab,
    int index,
    TabsState state, {
    required double tabWidth,
    required Widget child,
  }) {
    return Listener(
      onPointerUp: (event) {
        if (_closePressPosition != null) _closePressPosition = event.position;
        // הרצועה משלימה בחירה אחרי ה-Listener כשמחוות העכבר זכתה בזירה.
        scheduleMicrotask(() {
          final pending = _pendingTabSelection;
          _pendingTabSelection = null;
          if (pending == null || !mounted) return;
          // ה-state שנתפס ב-build עלול להיות מיושן עד השחרור.
          final bloc = context.read<TabsBloc>();
          final target = bloc.state.tabs.indexOf(pending);
          if (target != -1 && target != bloc.state.currentTabIndex) {
            bloc.add(SetCurrentTab(target));
          }
        });
      },
      onPointerCancel: (_) => _pendingTabSelection = null,
      onPointerDown: (PointerDownEvent event) {
        // מונע מבחירה קודמת להשפיע על שחרור הלחיצה הנוכחי.
        _pendingTabSelection = null;
        if (event.buttons == 4) {
          // בלשונית מפוצלת נסגרת רק החלונית שהחצי שלה נלחץ.
          if (tab is CombinedTab) {
            closePane(
              _paneAtDx(context, tab, event.localPosition.dx, tabWidth),
              context,
            );
          } else {
            closeTab(tab, context);
          }
          return;
        }
        if (event.buttons != 1) return;
        if (_hitTestCloseButton(context, event.position)) {
          _closePressPosition = event.position;
          return;
        }
        // מה-bloc ולא מה-state של ה-build: כרטיסיה שלא השתנתה אינה נבנית
        // מחדש (_HoverSelector), וה-state שנתפס בה ישן.
        final current = context.read<TabsBloc>().state;
        if (applyTabSelectionClick(context, tab, current)) return;
        if (index != current.currentTabIndex) {
          _pendingTabSelection = tab;
        }
      },
      child: AutoScrollBarrier(
        child: TabActivationRegion(
          selected: index == state.currentTabIndex,
          label: tabWidth < _kTabContentMinWidth ? tab.title : null,
          onActivate: () => _activateTab(context, tab),
          child: child,
        ),
      ),
    );
  }

  /// בחירה מהמקלדת או מקורא מסך.
  void _activateTab(BuildContext context, OpenedTab tab) {
    final bloc = context.read<TabsBloc>();
    final target = bloc.state.tabs.indexOf(tab);
    if (target != -1 && target != bloc.state.currentTabIndex) {
      bloc.add(SetCurrentTab(target));
    }
  }

  /// גרירת כרטיסיה מחוץ לחלון — ראו [CrossWindowTabDrag].
  final CrossWindowTabDrag _crossWindowDrag = CrossWindowTabDrag();

  @override
  void dispose() {
    _crossWindowDrag.dispose();
    _hoveredTab.dispose();
    _hoverCloseHeld.dispose();
    super.dispose();
  }

  List<AppContextMenuEntry> _buildTabContextMenuEntries(
    BuildContext menuCtx,
    OpenedTab tab,
    TabsState state,
  ) {
    return buildTabContextMenuEntries(
      context,
      tab,
      state,
      onCloseTab: (target) => closeTab(target, context),
      onCloseSelectedTabs: () => closeSelectedTabs(context),
    );
  }
}

/// מזהה לחיצה כפולה לאזור הריק של שורת הטאבים בלבד. הדחייה חייבת להיות
/// ב-isPointerAllowed: מזהה שנכנס ל-arena מחזיק אותה עד timeout ומעכב את
/// הלחיצה על כפתור ה-X של הטאב.
class _EmptyAreaDoubleTapRecognizer extends DoubleTapGestureRecognizer {
  _EmptyAreaDoubleTapRecognizer({super.debugOwner});

  bool Function(Offset globalPosition)? isPointerOnTab;

  @override
  bool isPointerAllowed(PointerDownEvent event) {
    if (isPointerOnTab?.call(event.position) ?? false) return false;
    return super.isPointerAllowed(event);
  }
}

class _HoverSelector extends StatefulWidget {
  const _HoverSelector(this.hovered, this.select, this.inputs, this.builder);

  final ValueListenable<OpenedTab?> hovered;
  final Object? Function(OpenedTab? hovered) select;

  /// כל השאר שהכרטיסיה תלויה בו: כל עוד הוא שווה, התוכן שנבנה נשמר.
  final Object inputs;
  final Widget Function(Key contentKey) builder;

  @override
  State<_HoverSelector> createState() => _HoverSelectorState();
}

class _HoverSelectorState extends State<_HoverSelector> {
  // המסכה מחליפה הורה לתוכן; המפתח משמר את הפוקוס במעבר.
  final _contentKey = GlobalKey();
  Object? _selected;
  Widget? _built;

  @override
  void initState() {
    super.initState();
    widget.hovered.addListener(_onHoverChanged);
  }

  @override
  void dispose() {
    widget.hovered.removeListener(_onHoverChanged);
    super.dispose();
  }

  @override
  void didUpdateWidget(_HoverSelector oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.inputs != oldWidget.inputs) _built = null;
  }

  void _onHoverChanged() {
    if (widget.select(widget.hovered.value) != _selected) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final selected = widget.select(widget.hovered.value);
    if (selected != _selected) {
      _selected = selected;
      _built = null;
    }
    return _built ??= widget.builder(_contentKey);
  }
}

/// כפתור החלפת שולחן העבודה. כשיש כמה שולחנות ובחלון רחב הוא גלולה אחת עם
/// האייקון ושם השולחן הפעיל — משטח קבוע אחד לריחוף וללחיצה, שהוא גם ההפרדה
/// מהכרטיסיות. בחלון בינוני הכרטיסיות והגלולות שבשורה צריכות את המקום,
/// ולכן נשאר כפתור האייקון לבדו, והשם מופיע ב-tooltip שלו.
class _WorkspaceSwitchButton extends StatelessWidget {
  const _WorkspaceSwitchButton({
    super.key,
    required this.shortcut,
    required this.onPressed,
    this.selected = false,
  });

  final bool selected;

  final String shortcut;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    // בלי WorkspaceBloc (בדיקות) ה-tooltip נשאר כמקודם.
    final (name, several) = context.select<WorkspaceBloc?, (String?, bool)>(
      (bloc) => (
        bloc?.state.activeWorkspace?.name,
        (bloc?.state.workspaces.length ?? 0) > 1,
      ),
    );
    final plainTooltip = context.settingsText(
      'החלף שולחן עבודה ({shortcut})',
      args: {'shortcut': shortcut},
    );
    final windowClass = WindowClass.of(context);
    if (name == null ||
        !several ||
        windowClass == WindowClass.compact ||
        windowClass == WindowClass.medium) {
      return AppIconButton(
        size: AppIconButtonSize.small,
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        icon: const Icon(OtzariaIcons.window_overlap_24_regular),
        isSelected: selected,
        tooltip: name == null
            ? plainTooltip
            : context.settingsText(
                'החלף שולחן עבודה ({shortcut}) · נוכחי: {name}',
                args: {'shortcut': shortcut, 'name': name},
              ),
        onPressed: onPressed,
      );
    }
    final theme = Theme.of(context);
    final height = AppIconButtonSize.small.extent(
      compact: AppDensity.of(context).isCompact,
    );
    const padding = AppTokens.spaceSM;
    final iconSize = AppIconButtonSize.small.iconSize;
    // גובה, פינות וגודל אייקון של כפתורי האייקון שלידה; טקסט במשקל רגיל,
    // פחות בולט מכותרת כרטיסיה. הצבע המושתק מ-BarButton.text. המשטח הקבוע
    // (`surfaceContainerHighest`, הנייטרלי של AppIconButton) עושה את ה-+ ואת
    // השם לחתיכה אחת גם בלי ריחוף, והוא שמבדיל את הגלולה מהכרטיסיות.
    final style = TextButton.styleFrom(
      backgroundColor: theme.colorScheme.surfaceContainerHighest,
      minimumSize: Size(height, height),
      fixedSize: Size.fromHeight(height),
      padding: const EdgeInsets.symmetric(horizontal: padding),
      iconSize: iconSize,
      textStyle: theme.textTheme.bodyMedium,
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      visualDensity: VisualDensity.standard,
    ).merge(theme.textButtonTheme.style);
    return Padding(
      // רווח קטן לפני הכרטיסיות, שהמשטח לא ייגע בכרטיסיה הראשונה.
      padding: const EdgeInsetsDirectional.only(end: AppTokens.spaceXS),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: _kWorkspaceNameMaxWidth),
        child: LayoutBuilder(
          builder: (context, constraints) {
            // שם שנחתך בשלוש נקודות מוצג במלואו ב-tooltip. שם שנכנס אינו
            // חוזר ב-tooltip — הוא כבר התווית הנגישה של הכפתור.
            final textScaler = MediaQuery.textScalerOf(context);
            // TextButton.icon מצמצם את הרווח מ-8 ל-4 בהגדלת טקסט.
            final iconLabelGap =
                8.0 -
                4.0 * (textScaler.scale(14.0) / 14.0 - 1.0).clamp(0.0, 1.0);
            final textRoom =
                constraints.maxWidth - padding * 2 - iconSize - iconLabelGap;
            final painter = TextPainter(
              text: TextSpan(text: name, style: theme.textTheme.bodyMedium),
              textDirection: Directionality.of(context),
              textScaler: textScaler,
              maxLines: 1,
              ellipsis: '…',
            )..layout(maxWidth: math.max(0.0, textRoom));
            final truncated = painter.didExceedMaxLines;
            painter.dispose();
            final button = Theme(
              data: theme.copyWith(
                // ui-lint: allow UIL-041 — כפתור שם שולחן העבודה צבוע כשאר כפתורי סרגל הכותרת (title-bar-workspace-name)
                textButtonTheme: TextButtonThemeData(style: style),
                tooltipTheme: truncated
                    ? theme.tooltipTheme.copyWith(excludeFromSemantics: true)
                    : null,
              ),
              child: BarButton.text(
                key: const ValueKey('title-bar-workspace-name'),
                text: name,
                icon: OtzariaIcons.window_overlap_24_regular,
                tooltip: truncated ? '$name\n$plainTooltip' : plainTooltip,
                maxLines: 1,
                onPressed: onPressed,
              ),
            );
            return Semantics(
              tooltip: truncated ? plainTooltip : null,
              child: button,
            );
          },
        ),
      ),
    );
  }
}
