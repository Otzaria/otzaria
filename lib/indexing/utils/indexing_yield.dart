import 'dart:async';
import 'dart:io';

import 'package:flutter/scheduler.dart';

final _measureYields = Platform.environment['OTZARIA_YIELD_ABLATION'] == '1';

class IndexingYieldAblation {
  static int frameWaits = 0;
  static int frameTimeouts = 0;
  static int eventLoopYields = 0;
  static int frameWaitUs = 0;

  static void reset() {
    frameWaits = frameTimeouts = eventLoopYields = frameWaitUs = 0;
  }

  static Map<String, int> snapshot() => {
    'frameWaits': frameWaits,
    'frameTimeouts': frameTimeouts,
    'eventLoopYields': eventLoopYields,
    'frameWaitUs': frameWaitUs,
  };
}

/// ממתין לפריים שכבר התבקש לפני תחילת אצוות רקע נוספת.
Future<void> yieldToIndexingForeground() async {
  final scheduler = SchedulerBinding.instance;
  if (scheduler.hasScheduledFrame && scheduler.framesEnabled) {
    final watch = _measureYields ? (Stopwatch()..start()) : null;
    if (_measureYields) IndexingYieldAblation.frameWaits++;
    try {
      await scheduler.endOfFrame.timeout(
        const Duration(milliseconds: 50),
        onTimeout: () {
          if (_measureYields) IndexingYieldAblation.frameTimeouts++;
        },
      );
    } finally {
      if (watch != null) {
        IndexingYieldAblation.frameWaitUs += watch.elapsedMicroseconds;
      }
    }
  } else {
    if (_measureYields) IndexingYieldAblation.eventLoopYields++;
    await Future<void>.delayed(Duration.zero);
  }
}
