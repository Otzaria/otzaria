import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/theme/layout_tokens.dart';

double _logicalWidthOf(ui.FlutterView view) {
  if (view.devicePixelRatio == 0) {
    return LayoutBreakpoints.expanded;
  }
  return view.physicalSize.width / view.devicePixelRatio;
}

/// ברירת המחדל בלי הקשר: התצוגה הראשונה של התהליך.
double _currentLogicalScreenWidth() {
  final views = ui.PlatformDispatcher.instance.views;
  if (views.isEmpty) {
    return LayoutBreakpoints.expanded;
  }
  return _logicalWidthOf(views.first);
}

// בלי רישום תלות, כדי שיעבוד גם מ-initState ומ-create של provider.
ui.FlutterView? _viewOf(BuildContext context) =>
    context.findAncestorWidgetOfExactType<View>()?.view;

/// הרוחב הלוגי של התצוגה ש-[context] מוצג בה, ל-`screenWidth` של הפונקציות
/// כאן; null (= ברירת המחדל) כשאין View מעליו.
double? readingLayoutWidthOf(BuildContext context) {
  final view = _viewOf(context);
  return view == null ? null : _logicalWidthOf(view);
}

/// כמו [readingLayoutWidthOf], אך נמדד מחדש בכל קריאה — למחזיקים ארוכי-חיים
/// (התצוגה של הקשר קבועה; גודלה לא).
double? Function() readingLayoutWidthResolverOf(BuildContext context) {
  final view = _viewOf(context);
  return () => view == null ? null : _logicalWidthOf(view);
}

bool isCompactReadingLayout({double? screenWidth}) {
  final effectiveWidth = screenWidth ?? _currentLogicalScreenWidth();
  return effectiveWidth < LayoutBreakpoints.compact;
}

/// PDF ללא העדפה נפרדת יורש את ההגדרה הישנה עד למיגרציה.
bool defaultReadingLeftPaneOpen({bool isPdf = false}) {
  if (isPdf) {
    final saved = Settings.getValue<bool>('key-default-pdf-sidebar-open');
    if (saved != null) return saved;
  }
  return Settings.getValue<bool>('key-default-sidebar-open') ?? false;
}

/// [hasSearchText] — טאב חדש שנפתח מחיפוש. אתחול הקורא אינו מחליט זאת שוב:
/// הוא רץ גם בשחזור טאב, ושם קובע המצב השמור (issue #4126).
bool shouldAutoOpenReadingLeftPane({
  double? screenWidth,
  bool hasSearchText = false,
  bool isPdf = false,
}) {
  final isDefaultOpen =
      hasSearchText || defaultReadingLeftPaneOpen(isPdf: isPdf);
  if (!isDefaultOpen) {
    return false;
  }

  return !isCompactReadingLayout(screenWidth: screenWidth);
}

bool resolveRestoredReadingLeftPaneState(
  Map<String, dynamic> json, {
  double? screenWidth,
  bool isPdf = false,
}) {
  final savedShowLeftPane = json['showLeftPane'];
  if (savedShowLeftPane is bool) {
    return savedShowLeftPane;
  }

  return shouldAutoOpenReadingLeftPane(screenWidth: screenWidth, isPdf: isPdf);
}
