import 'dart:ui';

import 'package:flutter/foundation.dart';

/// תיעוד רגע של לחיצה/מצביע לצורך ציור חיווי על פריימים של צילום והסרטה.
@immutable
class AppReportPointerSample {
  const AppReportPointerSample({
    required this.position,
    required this.viewportSize,
    required this.clickAge,
  });

  /// מיקום המצביע בקואורדינטות לוגיות של החלון.
  final Offset position;

  /// גודל האזור הלוכד בקואורדינטות לוגיות.
  final Size viewportSize;

  /// כמה זמן חלף מאז הלחיצה האחרונה, או `null` אם לא הייתה לחיצה לאחרונה.
  final Duration? clickAge;
}

/// עוקב אחר מיקום המצביע והלחיצות בחלון בזמן שצילום או הסרטת דיווח פעילים.
/// כשאינו פעיל אינו מבצע עבודה כלל.
class AppReportCapturePointerTracker {
  AppReportCapturePointerTracker({DateTime Function()? clock})
    : _clock = clock ?? DateTime.now;

  static const Duration clickHighlightDuration = Duration(milliseconds: 450);

  final DateTime Function() _clock;
  final ValueNotifier<bool> active = ValueNotifier<bool>(false);

  Offset? _position;
  Size? _viewportSize;
  DateTime? _lastClickAt;
  Offset? _lastClickPosition;

  void start() {
    _position = null;
    _viewportSize = null;
    _lastClickAt = null;
    _lastClickPosition = null;
    active.value = true;
  }

  void stop() {
    active.value = false;
    _position = null;
    _viewportSize = null;
    _lastClickAt = null;
    _lastClickPosition = null;
  }

  void recordHover(Offset localPosition, Size viewportSize) {
    if (!active.value) return;
    _position = localPosition;
    _viewportSize = viewportSize;
  }

  void recordDown(Offset localPosition, Size viewportSize) {
    if (!active.value) return;
    _position = localPosition;
    _viewportSize = viewportSize;
    _lastClickAt = _clock();
    _lastClickPosition = localPosition;
  }

  /// מחזיר דגימה נוכחית לציור על פריים, או `null` אם אין מיקום ידוע.
  AppReportPointerSample? sample() {
    if (!active.value) return null;
    final viewport = _viewportSize;
    final position = _position;
    if (viewport == null || position == null || viewport.isEmpty) return null;

    Duration? clickAge;
    final clickAt = _lastClickAt;
    if (clickAt != null) {
      final elapsed = _clock().difference(clickAt);
      if (elapsed <= clickHighlightDuration && !elapsed.isNegative) {
        clickAge = elapsed;
      }
    }
    return AppReportPointerSample(
      position: clickAge != null ? (_lastClickPosition ?? position) : position,
      viewportSize: viewport,
      clickAge: clickAge,
    );
  }

  void dispose() => active.dispose();
}
