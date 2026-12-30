import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:otzaria/core/external_activation_channel.dart';
import 'package:otzaria/core/external_activation_queue.dart';
import 'package:otzaria/core/external_uri_router.dart';
import 'package:otzaria/core/windowing/app_window_id.dart';
import 'package:otzaria/core/windowing/last_active_window.dart';

/// פותח קישור בחלון הזה. מחזיר `true` אם הקישור טופל.
typedef ExternalUriHandler = Future<bool> Function(String uriString);

/// חלון שמקבל קישורים, ואם הוא מוצג כרגע.
typedef _AttachedWindow = ({
  ExternalUriHandler handler,
  Future<bool> Function() isVisible,
});

/// הפעלות חיצוניות (otzaria:// וקבצים ממופע נוסף) ברמת התהליך: ערוץ, תור וניתוב.
/// החלון נרשם ב-[attachWindow] ופותח את הקישור בפועל.
class ExternalActivationService {
  ExternalActivationService({
    ExternalActivationQueue? queue,
    ExternalActivationChannel? channel,
    Stream<FileSystemEvent> Function(Directory dir)? watchDirectory,
    AppWindowId Function()? lastActiveWindow,
  }) : _queue = queue ?? const ExternalActivationQueue(),
       _channel = channel ?? ExternalActivationChannel(),
       _watchDirectory =
           watchDirectory ??
           ((dir) => FileSystemEntity.isWatchSupported
               ? dir.watch()
               : const Stream<FileSystemEvent>.empty()),
       _lastActiveWindow = lastActiveWindow ?? (() => LastActiveWindow.id);

  final ExternalActivationQueue _queue;
  final ExternalActivationChannel _channel;
  final Stream<FileSystemEvent> Function(Directory dir) _watchDirectory;
  final AppWindowId Function() _lastActiveWindow;

  late final CoalescingDrainRunner _drainRunner = CoalescingDrainRunner(
    _drainPending,
  );
  StreamSubscription<FileSystemEvent>? _watchSub;
  StreamSubscription<String>? _channelSub;
  ExternalUriHandler? _window;
  Future<bool> Function() _windowVisible = _alwaysVisible;
  bool _legacyQueueDrained = false;
  bool _disposed = false;
  Future<void>? _disposal;

  /// חלונות Dart באותו isolate, לפי סדר הרישום.
  final Map<AppWindowId, _AttachedWindow> _views = {};

  static Future<bool> _alwaysVisible() async => true;

  /// רושם את החלון הראשי כיעד המקומי.
  void attachWindow(
    ExternalUriHandler handler, {
    Future<bool> Function()? isVisible,
  }) {
    if (_disposed) return;
    _window = handler;
    _windowVisible = isVisible ?? _alwaysVisible;
  }

  /// מסיר את [handler] אם הוא הרשום; קישורים שיגיעו אחר כך לא יטופלו כאן.
  void detachWindow(ExternalUriHandler handler) {
    if (_window == handler) _window = null;
  }

  /// רושם חלון Dart כיעד אפשרי לקישורים שנוקזו.
  void attachViewWindow(
    AppWindowId id,
    ExternalUriHandler handler, {
    required Future<bool> Function() isVisible,
  }) {
    if (_disposed) return;
    _views[id] = (handler: handler, isVisible: isVisible);
  }

  void detachViewWindow(AppWindowId id, ExternalUriHandler handler) {
    if (_views[id]?.handler == handler) _views.remove(id);
  }

  /// מפעיל את הערוץ, מטפל בקישורים שהמתינו בפלטפורמה, מנטר את התור ומנקז.
  Future<void> start() async {
    if (_disposed) return;
    await _channel.initialize();
    if (_disposed) return;
    await _channelSub?.cancel();
    if (_disposed) return;
    _channelSub = _channel.uriStrings.listen((uriString) {
      unawaited(_deliverToWindowOrHere(uriString));
    });

    final pendingPlatformUris = await _channel.takePendingUriStrings();
    for (final uriString in pendingPlatformUris) {
      if (_disposed) return;
      await _deliverToWindowOrHere(uriString);
    }
    if (_disposed) return;

    final queuePath = await _queue.resolveQueueFilePath();
    if (_disposed) return;
    final queueFile = File(queuePath);
    await queueFile.parent.create(recursive: true);
    if (_disposed) return;

    await _watchSub?.cancel();
    if (_disposed) return;
    _watchSub = _watchDirectory(queueFile.parent).listen(
      (event) {
        final normalizedPath = event.path.replaceAll('\\', '/');
        final normalizedQueuePath = queuePath.replaceAll('\\', '/');
        if (normalizedPath != normalizedQueuePath) {
          return;
        }

        unawaited(processPending());
      },
      onError: (error, stackTrace) {
        debugPrint('External activation watch failed: $error\n$stackTrace');
      },
    );

    await processPending();
  }

  /// מנקז את התור; קריאה באמצע ניקוז גורמת לניקוז נוסף מיד אחריו.
  Future<void> processPending() =>
      _disposed ? Future.value() : _drainRunner.run();

  /// מפסיק מסירה מיד; כל הקריאות מחכות לאותו ביטול של המנויים הנייטיביים.
  /// start שכבר ממתין ל-I/O אינו רשאי לרשום מנוי לאחר הסגירה.
  Future<void> dispose() {
    final disposal = _disposal;
    if (disposal != null) return disposal;
    final closed = Completer<void>();
    _disposal = closed.future;
    _disposed = true;
    _window = null;
    _views.clear();
    unawaited(
      _cancelSubscriptions().then<void>(
        (_) => closed.complete(),
        onError: (Object error, StackTrace stack) =>
            closed.completeError(error, stack),
      ),
    );
    return closed.future;
  }

  Future<void> _cancelSubscriptions() async {
    final watch = _watchSub;
    final channel = _channelSub;
    _watchSub = null;
    _channelSub = null;
    try {
      // מסירים את ה-handler מיד: שירות חדש עשוי להירשם באותו ערוץ
      // בזמן שביטול ה-watcher הישן עדיין ממתין למערכת ההפעלה.
      _channel.dispose();
    } finally {
      await Future.wait<void>([
        if (watch != null) watch.cancel(),
        if (channel != null) channel.cancel(),
      ]);
    }
  }

  Future<void> _drainPending() async {
    if (_window == null) return;
    try {
      final pendingUris = [
        if (!_legacyQueueDrained) ...await _queue.drainLegacyUriStrings(),
        ...await _queue.drainUriStrings(),
      ];
      _legacyQueueDrained = true;
      for (final uriString in pendingUris) {
        await _routeDrainedUri(uriString);
      }
    } catch (e, stackTrace) {
      debugPrint('External activation polling failed: $e\n$stackTrace');
    }
  }

  /// מפנה קישור שנוקז אל החלון הגלוי שהיה פעיל אחרון, או מטפל בו כאן.
  ///
  /// הראשי הוא המנקז היחיד, ולכן בלי ההפניה הזו הקישור היה נפתח תמיד בו —
  /// גם כשהמשתמש עובד בחלון אחר.
  Future<void> _routeDrainedUri(String uriString) async {
    if (_disposed) return;
    final uri = Uri.tryParse(uriString);
    final action = uri == null ? null : ExternalUriRouter.parseUri(uri);
    if (action case SwitchToTabAction(window: final window?)) {
      await _deliverToWindow(window, uriString);
      return;
    }
    // "חלון חדש" לא ביקש חלון קיים — אין למי להפנות.
    if (action is! OpenNewWindowAction) {
      final view = await _viewWindowTarget();
      if (_disposed) return;
      if (view != null && await view(uriString)) return;
    }
    await _deliverHere(uriString);
  }

  /// החלון הגלוי שהיה פעיל אחרון. ראשי מוסתר אינו מוחזר כל עוד חלון אחר
  /// גלוי; `null` — החלון הראשי.
  Future<ExternalUriHandler?> _viewWindowTarget() async {
    if (_views.isEmpty) return null;
    final last = _views[_lastActiveWindow()];
    if (last != null && await last.isVisible()) return last.handler;
    if (await _windowVisible()) return null;
    for (final view in _views.values.toList().reversed) {
      if (await view.isVisible()) return view.handler;
    }
    // אין חלון גלוי: הראשי מציג את עצמו.
    return null;
  }

  /// קישור שמציין חלון (כרטיסיה ב-Jump List) נמסר רק לחלון הזה.
  Future<bool> _deliverToWindowOrHere(String uriString) {
    final uri = Uri.tryParse(uriString);
    final action = uri == null ? null : ExternalUriRouter.parseUri(uri);
    if (action case SwitchToTabAction(window: final window?)) {
      return _deliverToWindow(window, uriString);
    }
    return _deliverHere(uriString);
  }

  /// ⚠️ חלון שנסגר מאז שהרשימה נבנתה — מתעלמים. מיקום הכרטיסיה שייך לחלון
  /// ההוא, ובחלון אחר הוא היה פותח כרטיסיה אחרת. ראשי מוסתר נחשב סגור.
  Future<bool> _deliverToWindow(AppWindowId window, String uriString) async {
    if (_disposed) return false;
    if (window == AppWindowId.primary) {
      if (!await _windowVisible()) return false;
      return _deliverHere(uriString);
    }
    final view = _views[window];
    if (view == null || !await view.isVisible() || _views[window] != view) {
      return false;
    }
    return view.handler(uriString);
  }

  Future<bool> _deliverHere(String uriString) {
    final window = _window;
    return window == null ? Future.value(false) : window(uriString);
  }
}
