import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:otzaria/core/input/input_modality.dart';
import 'package:otzaria/core/windowing/window_fullscreen_cubit.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/navigation/title_bar_flyout/title_bar_flyout_controller.dart';
import 'package:otzaria/navigation/view/vertical_reading_tab_strip.dart'
    show kCollapsedTabsColumnWidth;
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:otzaria/theme/app_density.dart';
import 'package:otzaria/theme/layout_tokens.dart';
import 'package:otzaria/widgets/layout/adaptive_side_pane.dart';
import 'package:otzaria/widgets/layout/side_pane_specs.dart';

/// הרוחב שנשאר לקורא (הספר והחלונית שלידו) בחלון בגודל [window]: בלי עמודת
/// הניווט, החלונית הנעוצה של פס הכותרת ([dockWidth]) ועמודת הכרטיסיות שבצד.
/// 0 בחלון צר, שבו החלונית היא תמיד שכבה.
///
/// במצומצם החלונית מוצגת צרה מהרוחב השמור שלה ([AppDensity.widthScaleOf]);
/// מה שנחסך כך נוסף לתוצאה, ולכן משווים אותה תמיד לרוחב השמור המלא.
///
/// מחושב מההגדרות ולא נמדד: ההחלטה מתקבלת לפני שהקורא מוצג, ולפעמים לפני
/// שעמודת הכרטיסיות מופיעה. [sideInsets] — שולי המערכת בצדי החלון (מגרעת
/// בטלפון לרוחב).
double _readerWidth(
  Size window, {
  double sideInsets = 0,
  double dockWidth = 0,
  bool isFullscreen = false,
}) {
  if (window.width < LayoutBreakpoints.compact) return 0;
  final width = window.width - sideInsets;
  final scale = _widthScale(window);
  final savedByNarrowPane = _savedPaneWidth() * (1 - scale);
  if (isFullscreen) return width + savedByNarrowPane;
  final besideRail = width - _railWidth(window) - dockWidth;
  return besideRail - _tabsColumnWidth(besideRail, scale) + savedByNarrowPane;
}

/// הרוחב השמור של חלונית הניווט, תמיד ברוחב הרגיל.
double _savedPaneWidth() =>
    Settings.getValue<double>('key-sidebar-width', defaultValue: 300) ?? 300;

bool _isCompact(Size window) =>
    Settings.getValue<bool>(SettingsRepository.keyCompactMenuMode) ??
    AppDensity.isSmallWindow(window);

/// היחס שבו כלים ברוחב קבוע מוצגים בחלון ([AppDensity.widthScaleOf]).
double _widthScale(Size window) => AppDensity.widthScaleFor(
  isCompact: _isCompact(window),
  windowWidth: window.width,
  textScale: ui.PlatformDispatcher.instance.textScaleFactor,
);

/// עמודת הניווט והקו שבינה לתוכן. אייקונים בלבד רק ב"מצומצם" שהמשתמש בחר.
double _railWidth(Size window) {
  const divider = 1;
  if (!_isCompact(window)) return LayoutConstraints.navRailWidth + divider;
  if (Settings.getValue<bool>(SettingsRepository.keyCompactMenuMode) == null) {
    return LayoutConstraints.navRailWidthCompact + divider;
  }
  // כמו ThemeData.materialTapTargetSize, שקובע את רוחב הפריט: מגע בנייד, אלא
  // אם המצביע האחרון שם הוא עכבר ([InputModalityScope]).
  final touch = switch (defaultTargetPlatform) {
    TargetPlatform.android ||
    TargetPlatform.iOS => !(InputModality.lastPointerIsMouse ?? false),
    TargetPlatform.fuchsia => true,
    _ => false,
  };
  return (touch
          ? kMinInteractiveDimension
          : LayoutConstraints.navRailWidthIconOnly) +
      divider;
}

/// הרוחב ש-`ReadingTabsSidePanel` שומר לעמודת הכרטיסיות מתוך [available].
double _tabsColumnWidth(double available, double widthScale) {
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
  return (saved * widthScale).clamp(
    minWidth,
    (available - LayoutConstraints.minContentBesideTabsColumn).clamp(
      minWidth,
      SettingsRepository.maxReadingTabsColumnWidth * widthScale,
    ),
  );
}

double _readerWidthOf(
  ui.FlutterView view,
  TitleBarFlyoutController flyouts, {
  bool isFullscreen = false,
}) {
  final ratio = view.devicePixelRatio;
  if (ratio == 0) return LayoutBreakpoints.expanded;
  final window = view.physicalSize / ratio;
  return _readerWidth(
    window,
    dockWidth: flyouts.dockedWidthIn(window.width),
    sideInsets: (view.padding.left + view.padding.right) / ratio,
    isFullscreen: isFullscreen,
  );
}

/// ברירת המחדל בלי הקשר: התצוגה הראשונה של התהליך.
double _currentReaderWidth() {
  final views = ui.PlatformDispatcher.instance.views;
  return views.isEmpty
      ? LayoutBreakpoints.expanded
      : _readerWidthOf(views.first, TitleBarFlyoutController.current);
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
  final flyouts = TitleBarFlyoutController.of(context);
  return () => view == null
      ? null
      : _readerWidthOf(
          view,
          flyouts,
          isFullscreen: fullscreen?.state ?? false,
        );
}

/// האם חלונית הניווט נדחסת ליד התוכן בקורא ברוחב [screenWidth]: יש מקום
/// לרוחב השמור שלה ועוד [minMainContentWidth] לתוכן (התנאי של
/// `AdaptiveSidePane`). אחרת היא הייתה נפתחת מיד כשכבה עם הצללה על הספר.
/// [minMainContentWidth] ברירת המחדל: זו של קורא הטקסט.
bool readingLeftPaneFitsSideBySide({
  double? screenWidth,
  double? minMainContentWidth,
}) {
  return AdaptiveSidePane.fitsSideBySide(
    availableWidth: screenWidth ?? _currentReaderWidth(),
    occupiedByPane: _savedPaneWidth(),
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
