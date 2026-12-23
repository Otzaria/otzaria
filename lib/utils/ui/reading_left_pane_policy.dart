import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:otzaria/core/windowing/window_fullscreen_cubit.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/navigation/view/vertical_reading_tab_strip.dart'
    show kCollapsedTabsColumnWidth;
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:otzaria/theme/app_density.dart';
import 'package:otzaria/theme/layout_tokens.dart';
import 'package:otzaria/widgets/layout/adaptive_side_pane.dart';
import 'package:otzaria/widgets/layout/side_pane_specs.dart';

/// הרוחב שנשאר לקורא (הספר והחלונית שלידו) בחלון בגודל [window]: בלי עמודת
/// הניווט ועמודת הכרטיסיות שבצד. 0 בחלון צר, שבו החלונית היא תמיד שכבה.
///
/// מחושב מההגדרות ולא נמדד: ההחלטה מתקבלת לפני שהקורא מוצג, ולפעמים לפני
/// שעמודת הכרטיסיות מופיעה. [sideInsets] — שולי המערכת בצדי החלון (מגרעת
/// בטלפון לרוחב).
double _readerWidth(
  Size window, {
  double sideInsets = 0,
  bool isFullscreen = false,
}) {
  if (window.width < LayoutBreakpoints.compact) return 0;
  final width = window.width - sideInsets;
  if (isFullscreen) return width;
  final compact =
      Settings.getValue<bool>(SettingsRepository.keyCompactMenuMode) ??
      AppDensity.isSmallWindow(window);
  final railWidth = compact
      ? LayoutConstraints.navRailWidthCompact
      : LayoutConstraints.navRailWidth;
  final besideRail = width - railWidth - _railDividerWidth;
  return besideRail - _tabsColumnWidth(besideRail);
}

/// הקו שבין עמודת הניווט לתוכן.
const double _railDividerWidth = 1;

/// הרוחב ש-`ReadingTabsSidePanel` שומר לעמודת הכרטיסיות מתוך [available].
double _tabsColumnWidth(double available) {
  if (Settings.getValue<String>(SettingsRepository.keyReadingTabsPlacement) !=
      SettingsRepository.readingTabsPlacementSide) {
    return 0;
  }
  if (Settings.getValue<bool>(
        SettingsRepository.keyReadingTabsColumnCollapsed,
      ) ??
      false) {
    return kCollapsedTabsColumnWidth;
  }
  const minWidth = SettingsRepository.minReadingTabsColumnWidth;
  final saved =
      Settings.getValue<double>(SettingsRepository.keyReadingTabsColumnWidth) ??
      SettingsRepository.defaultReadingTabsColumnWidth;
  return saved.clamp(
    minWidth,
    (available - LayoutConstraints.minContentBesideTabsColumn).clamp(
      minWidth,
      SettingsRepository.maxReadingTabsColumnWidth,
    ),
  );
}

double _readerWidthOf(ui.FlutterView view, {bool isFullscreen = false}) {
  final ratio = view.devicePixelRatio;
  if (ratio == 0) return LayoutBreakpoints.expanded;
  return _readerWidth(
    view.physicalSize / ratio,
    sideInsets: (view.padding.left + view.padding.right) / ratio,
    isFullscreen: isFullscreen,
  );
}

/// ברירת המחדל בלי הקשר: התצוגה הראשונה של התהליך.
double _currentReaderWidth() {
  final views = ui.PlatformDispatcher.instance.views;
  return views.isEmpty
      ? LayoutBreakpoints.expanded
      : _readerWidthOf(views.first);
}

/// הרוחב שהחלון של [context] נותן לקורא (ראה [_readerWidth]), ל-`screenWidth`
/// של הפונקציות כאן; null (= ברירת המחדל) כשאין View מעליו.
double? readingLayoutWidthOf(BuildContext context) =>
    readingLayoutWidthResolverOf(context)();

/// כמו [readingLayoutWidthOf], אך נמדד מחדש בכל קריאה — למחזיקים ארוכי-חיים
/// (התצוגה של הקשר קבועה; גודלה לא).
double? Function() readingLayoutWidthResolverOf(BuildContext context) {
  // בלי רישום תלות, כדי שיעבוד גם מ-initState ומ-create של provider.
  final view = context.findAncestorWidgetOfExactType<View>()?.view;
  final fullscreen = context.read<WindowFullscreenCubit?>();
  return () => view == null
      ? null
      : _readerWidthOf(view, isFullscreen: fullscreen?.state ?? false);
}

/// האם חלונית הניווט נדחסת ליד התוכן בקורא ברוחב [screenWidth]: יש מקום
/// לרוחב השמור שלה ועוד [minMainContentWidth] לתוכן (התנאי של
/// `AdaptiveSidePane`). אחרת היא הייתה נפתחת מיד כשכבה עם הצללה על הספר.
/// [minMainContentWidth] ברירת המחדל: זו של קורא הטקסט.
bool readingLeftPaneFitsSideBySide({
  double? screenWidth,
  double? minMainContentWidth,
}) {
  final paneWidth =
      Settings.getValue<double>('key-sidebar-width', defaultValue: 300) ?? 300;
  return AdaptiveSidePane.fitsSideBySide(
    availableWidth: screenWidth ?? _currentReaderWidth(),
    occupiedByPane: paneWidth,
    minMainContentWidth:
        minMainContentWidth ?? SidePaneSpecs.textReaderNav.minMainContentWidth,
  );
}

/// הרוחב המזערי שנשאר לתוכן ליד חלונית הניווט בקורא של [book].
double minContentBesideReadingLeftPane(Book book) => book is PdfBook
    ? SidePaneSpecs.pdfReaderNav.minMainContentWidth
    : SidePaneSpecs.textReaderNav.minMainContentWidth;

/// [hasSearchText] — טאב חדש שנפתח מחיפוש. אתחול הקורא אינו מחליט זאת שוב:
/// הוא רץ גם בשחזור טאב, ושם קובע המצב השמור (issue #4126).
bool shouldAutoOpenReadingLeftPane({
  double? screenWidth,
  bool hasSearchText = false,
  double? minMainContentWidth,
}) {
  final isDefaultOpen =
      hasSearchText ||
      (Settings.getValue<bool>('key-default-sidebar-open') ?? false);
  if (!isDefaultOpen) {
    return false;
  }

  return readingLeftPaneFitsSideBySide(
    screenWidth: screenWidth,
    minMainContentWidth: minMainContentWidth,
  );
}

bool resolveRestoredReadingLeftPaneState(
  Map<String, dynamic> json, {
  double? screenWidth,
}) {
  final savedShowLeftPane = json['showLeftPane'];
  if (savedShowLeftPane is bool) {
    return savedShowLeftPane;
  }

  return shouldAutoOpenReadingLeftPane(screenWidth: screenWidth);
}
