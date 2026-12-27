import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/plugins/models/installed_plugin.dart';
import 'package:otzaria/plugins/models/plugin_context_menu_item.dart';
import 'package:otzaria/plugins/models/plugin_manifest.dart';
import 'package:otzaria/plugins/models/plugin_permission_grant.dart';
import 'package:otzaria/plugins/models/plugin_published_record.dart';
import 'package:otzaria/plugins/models/plugin_toolbar_item.dart';
import 'package:otzaria/plugins/models/plugin_when_condition.dart';
import 'package:otzaria/plugins/models/plugin_valid_permissions.dart';
import 'package:otzaria/plugins/plugin_constants.dart';
import 'package:otzaria/plugins/repository/plugin_registry_repository.dart';
import 'package:otzaria/plugins/services/plugin_startup_contributions_service.dart';
import 'package:otzaria/plugins/services/context_menu_registry.dart';
import 'package:otzaria/plugins/services/plugin_highlight_registry.dart';
import 'package:otzaria/plugins/services/plugin_lazy_activation_service.dart';
import 'package:otzaria/plugins/services/plugin_page_launcher.dart';
import 'package:otzaria/plugins/services/plugin_restore_state_store.dart';
import 'package:otzaria/plugins/services/plugin_runtime_dispatcher.dart';
import 'package:otzaria/plugins/services/plugin_webview_runtime.dart';
import 'package:otzaria/plugins/utils/plugin_safe_mode.dart';
import 'package:otzaria/plugins/services/plugin_toolbar_registry.dart';

part 'plugin_runtime_dispatcher_events_cases.dart';
part 'plugin_runtime_dispatcher_instances_cases.dart';
part 'plugin_runtime_dispatcher_lifecycle_cases.dart';

// ── fake repository לשליטה ב-enabled/permission בלי SQLite ────────────────
class _FakeRegistryRepo extends Fake implements PluginRegistryRepository {
  _FakeRegistryRepo({this.enabled = true, this.permission = true});
  final bool enabled;
  final bool? permission;

  @override
  Future<bool> getIsEnabled(String pluginId) async => enabled;

  @override
  Future<bool?> getPermission(String pluginId, String permission) async =>
      this.permission;
}

class _EnabledGateRepo extends _FakeRegistryRepo {
  final entered = Completer<void>();
  final result = Completer<bool>();

  @override
  Future<bool> getIsEnabled(String pluginId) {
    if (!entered.isCompleted) entered.complete();
    return result.future;
  }
}

class _TabClosingRepo extends Fake implements PluginRegistryRepository {
  _TabClosingRepo({this.onFirstEnabledCheck, this.onPermissionCheck});
  final VoidCallback? onFirstEnabledCheck;
  final void Function(String pluginId)? onPermissionCheck;
  bool _enabledFired = false;

  @override
  Future<bool> getIsEnabled(String pluginId) async {
    await Future<void>.delayed(Duration.zero);
    if (!_enabledFired) {
      _enabledFired = true;
      onFirstEnabledCheck?.call();
    }
    return true;
  }

  @override
  Future<bool?> getPermission(String pluginId, String permission) async {
    await Future<void>.delayed(Duration.zero);
    onPermissionCheck?.call(pluginId);
    return true;
  }
}

// ── fake repository לסנכרון תרומות עלייה (הרשאות מוענקות, בלי SQLite) ──────
class _ContributionsRepo extends Fake implements PluginRegistryRepository {
  static const _granted = ['app.startup_contributions', 'reader.toolbar'];

  @override
  Future<List<PluginPermissionGrant>> getPluginPermissions(String id) async => [
    for (final permission in _granted)
      PluginPermissionGrant(
        pluginId: id,
        permission: permission,
        granted: true,
        grantedAt: DateTime(2026),
      ),
  ];

  @override
  Future<List<String>> getGrantedPermissionNames(String id) async =>
      withBaselinePermissions(_granted);

  @override
  Future<List<PluginPublishedRecord>> getPluginPublishedRecords(
    String pluginId,
  ) async => const [];
}

class _FakeWebViewController extends Fake implements InAppWebViewController {
  int loadUrlCalls = 0;
  int evaluateJavascriptCalls = 0;
  URLRequest? lastUrlRequest;

  @override
  Future<void> loadUrl({
    required URLRequest urlRequest,
    WebUri? allowingReadAccessTo,
    Uri? iosAllowingReadAccessTo,
  }) async {
    loadUrlCalls++;
    lastUrlRequest = urlRequest;
  }

  @override
  Future<dynamic> evaluateJavascript({
    required String source,
    ContentWorld? contentWorld,
  }) async {
    evaluateJavascriptCalls++;
    return null;
  }
}

// ── fake controller פשוט עבור בדיקות שלא דורשות הפעלת methods ─────────────
// registerController רק שומר את ה-object במפה; אין קריאות ל-methods שלו
// בטסטים אלה (אנחנו לא מפעילים dispatchEvent שדורש SQLite).
class _FakeController extends Fake implements InAppWebViewController {}

// ── fake controller שמתעד pause/resume ואירועי lifecycle ל-JS ─────────────
class _LifecycleFakeController extends Fake implements InAppWebViewController {
  int pauseCalls = 0;
  int resumeCalls = 0;
  final List<String> jsEvents = [];
  final List<MemoryUsageTargetLevel> memoryLevels = [];
  final List<bool> mediaSuspension = [];

  @override
  Future<void> pause() async => pauseCalls++;

  @override
  Future<void> setMemoryUsageTargetLevel(MemoryUsageTargetLevel level) async =>
      memoryLevels.add(level);

  @override
  Future<void> resume() async => resumeCalls++;

  @override
  Future<void> setAllMediaPlaybackSuspended({required bool suspended}) async =>
      mediaSuspension.add(suspended);

  @override
  Future<dynamic> evaluateJavascript({
    required String source,
    ContentWorld? contentWorld,
  }) async {
    jsEvents.add(source);
    return null;
  }

  // המסלול האסינכרוני של הדיספצ'ר: בדיקת חיוּת + מסירת אירוע לטאב שהוחיה
  // בקריאה אחת. ברירת המחדל מדמה דף חי (true); שינוי callAsyncOutcome מדמה
  // דף זומבי ('no-page-world') או גשר מת (null דרך חריגה). מסירות נרשמות
  // ב-jsEvents רק כשהדף חי — בדף זומבי האירוע לא מגיע למאזינים.
  Object? callAsyncOutcome = true;
  int reloadCalls = 0;

  @override
  Future<void> reload() async => reloadCalls++;

  @override
  Future<CallAsyncJavaScriptResult?> callAsyncJavaScript({
    required String functionBody,
    Map<String, dynamic> arguments = const <String, dynamic>{},
    ContentWorld? contentWorld,
  }) async {
    if (callAsyncOutcome == true && functionBody.contains('dispatchEvent')) {
      jsEvents.add(functionBody);
    }
    return CallAsyncJavaScriptResult(value: callAsyncOutcome);
  }
}

// ── fake controller ש-evaluateJavascript שלו נעצר עד לשחרור gate ────────────
// לבדיקת מסירה מקבילית: תוסף תקוע לא חוסם מסירה לשאר.
class _GatedController extends Fake implements InAppWebViewController {
  final List<String> jsEvents = [];
  Completer<void>? gate;

  @override
  Future<dynamic> evaluateJavascript({
    required String source,
    ContentWorld? contentWorld,
  }) async {
    if (gate != null) await gate!.future;
    jsEvents.add(source);
    return null;
  }
}

// ── fake controller שה-eval שלו פג בזמן (TimeoutException) ─────────────────
// זורק ישירות במקום להיתקע 3 שניות אמיתיות: הדיספצ'ר עוטף כל eval ב-.timeout,
// ומה שנבדק כאן הוא מה שקורה אחרי שפג הזמן — לא מנגנון ה-timeout של Dart.
class _TimingOutController extends Fake implements InAppWebViewController {
  bool timeOut = true;
  int evalCalls = 0;
  int pauseCalls = 0;
  int resumeCalls = 0;

  @override
  Future<void> pause() async => pauseCalls++;

  @override
  Future<void> resume() async => resumeCalls++;

  @override
  Future<dynamic> evaluateJavascript({
    required String source,
    ContentWorld? contentWorld,
  }) async {
    evalCalls++;
    if (timeOut) throw TimeoutException('eval timed out');
    return null;
  }
}

// ── fake controller עם pause/resume שניתן לעכב (gate) — לבדיקת serialization.
// מתעד סדר פעולות כדי לבדוק עצמאות בין מופעים וסדר בתוך כל מופע.
class _SlowController extends Fake implements InAppWebViewController {
  _SlowController(this.name, this.log);
  final String name;
  final List<String> log;
  Completer<void>? pauseGate;
  Completer<void>? resumeGate;

  /// מעכב את אירוע ה-JS 'plugin.suspended' (מדמה תוסף שמאחר להשלים אותו).
  Completer<void>? jsGate;

  @override
  Future<void> pause() async {
    log.add('$name:pause:start');
    if (pauseGate != null) await pauseGate!.future;
    log.add('$name:pause:end');
  }

  @override
  Future<void> resume() async {
    log.add('$name:resume:start');
    if (resumeGate != null) await resumeGate!.future;
    log.add('$name:resume:end');
  }

  @override
  Future<dynamic> evaluateJavascript({
    required String source,
    ContentWorld? contentWorld,
  }) async {
    final kind = source.contains('suspended')
        ? 'suspended'
        : source.contains('resumed')
        ? 'resumed'
        : 'other';
    if (kind == 'suspended' && jsGate != null) await jsGate!.future;
    log.add('$name:js:$kind');
    return null;
  }
}

// ── helpers ──────────────────────────────────────────────────────────────────

const _kPid = 'dispatcher.test.plugin';

PluginRuntimeDispatcher get _d => PluginRuntimeDispatcher.instance;

/// מפתח המופע הקדמי הדיפולטי של [pluginId] — קיצור לבדיקות.
PluginInstanceKey _fg(
  String pluginId, [
  String instanceId = PluginInstanceIds.defaultForeground,
]) => (pluginId: pluginId, instanceId: instanceId);

void _cleanupControllers() {
  _d.unregisterController(_kPid);
  _d.unregisterController(_kPid, instanceId: 'background');
}

void _cleanupCallbacks() {
  _d.unregisterReloadCallback(_kPid);
  _d.unregisterReloadCallback(_kPid, instanceId: 'background');
  PluginHighlightRegistry.instance.removePlugin(_kPid);
}

late PluginRuntimeDispatcher dispatcher;

void main() {
  setUp(() async {
    dispatcher = PluginRuntimeDispatcher.instance;
    await dispatcher.prepareForAppRestart();
    // prepareForAppRestart משאיר את _shutdownMode במצב 'restart'.
    // register+unregister של controller דמה מאפס חזרה ל-idle כך
    // שבדיקות הבאות (כמו reloadPlugin) לא יידחו על ידי בדיקת shutdownMode.
    dispatcher.registerController('__test_reset__', _FakeController());
    dispatcher.unregisterController('__test_reset__');
  });

  for (final waitAtSafeMode in [true, false]) {
    test(
      'old lazy boot cannot retarget or requeue after ${waitAtSafeMode ? "safe mode" : "enabled lookup"} await',
      () async {
        const pluginId = 'lazy-generation-regression';
        final lazy = PluginLazyActivationService.instance;
        final oldController = _LifecycleFakeController();
        final newController = _LifecycleFakeController();
        final safeModeGate = Completer<void>();
        final repository = _EnabledGateRepo();
        dispatcher.repositoryForTesting = waitAtSafeMode
            ? _FakeRegistryRepo()
            : repository;
        if (waitAtSafeMode) PluginSafeMode.ready = safeModeGate.future;
        lazy.syncPlugin(
          pluginId,
          broadcastTopics: const {},
          scheduleStartup: false,
        );
        lazy.backgroundActivator = (_) async {};
        dispatcher.registerController(
          pluginId,
          oldController,
          instanceId: PluginInstanceIds.background,
        );
        Future<void>? flushing;
        try {
          lazy.queueTargetedEvent(pluginId, 'click', {'n': 1});
          final oldGeneration = lazy.activationGeneration(pluginId);
          flushing = lazy.onBackgroundInstanceReady(
            pluginId,
            generation: oldGeneration,
          );
          if (waitAtSafeMode) {
            await pumpEventQueue();
          } else {
            await repository.entered.future;
          }
          lazy.onBackgroundProcessGone(pluginId, generation: oldGeneration);
          dispatcher.unregisterController(
            pluginId,
            instanceId: PluginInstanceIds.background,
          );
          dispatcher.registerController(
            pluginId,
            newController,
            instanceId: PluginInstanceIds.background,
          );
          lazy.queueTargetedEvent(pluginId, 'click', {'n': 2});
          if (waitAtSafeMode) {
            safeModeGate.complete();
          } else {
            repository.result.complete(true);
          }
          await flushing;
          expect(oldController.jsEvents, isEmpty);
          expect(newController.jsEvents, isEmpty);
          expect(lazy.isBootPending(pluginId), isTrue);

          await lazy.onBackgroundInstanceReady(
            pluginId,
            generation: lazy.activationGeneration(pluginId),
          );
          expect(newController.jsEvents, hasLength(1));
          expect(newController.jsEvents.single, contains('"n":2'));
        } finally {
          if (!safeModeGate.isCompleted) safeModeGate.complete();
          if (!repository.result.isCompleted) repository.result.complete(true);
          await flushing;
          lazy.backgroundActivator = null;
          lazy.removePlugin(pluginId);
          dispatcher.unregisterController(
            pluginId,
            instanceId: PluginInstanceIds.background,
          );
          dispatcher.repositoryForTesting = PluginRegistryRepository();
          PluginSafeMode.resetForTesting();
        }
      },
    );
  }

  test('lazy boot flush never falls back to a foreground instance', () async {
    const pluginId = 'lazy-background-only';
    final lazy = PluginLazyActivationService.instance;
    final foreground = _LifecycleFakeController();
    dispatcher.repositoryForTesting = _FakeRegistryRepo();
    lazy.syncPlugin(
      pluginId,
      broadcastTopics: const {},
      scheduleStartup: false,
    );
    lazy.backgroundActivator = (_) async {};
    dispatcher.registerController(pluginId, foreground);
    try {
      lazy.queueTargetedEvent(pluginId, 'click', {'n': 1});
      await lazy.onBackgroundInstanceReady(
        pluginId,
        generation: lazy.activationGeneration(pluginId),
      );
      expect(foreground.jsEvents, isEmpty);
    } finally {
      lazy.backgroundActivator = null;
      lazy.removePlugin(pluginId);
      dispatcher.unregisterController(pluginId);
      dispatcher.repositoryForTesting = PluginRegistryRepository();
    }
  });

  test('runtime events and reload wait for the decision and stay blocked in safe mode', () async {
    final decision = Completer<void>();
    PluginSafeMode.ready = decision.future;
    var reloads = 0;
    dispatcher.registerController('safe-test', _FakeController());
    dispatcher.registerReloadCallback('safe-test', () async => reloads++);
    addTearDown(() {
      dispatcher.unregisterController('safe-test');
      dispatcher.unregisterReloadCallback('safe-test');
      PluginSafeMode.resetForTesting();
    });
    var completed = false;
    final operations = Future.wait([
      dispatcher.reloadPlugin('safe-test'),
      dispatcher.dispatchEvent('reader.changed', const {}),
      dispatcher.dispatchEventToPlugin('safe-test', 'reader.changed', const {}),
    ]).then((_) => completed = true);
    await pumpEventQueue();
    expect(completed, isFalse);
    PluginSafeMode.active.value = true;
    decision.complete();
    await operations;
    expect(reloads, 0);
  });

  test(
    'prepareForAppShutdown tears down controllers and blocks re-registering',
    () async {
      final firstController = _FakeWebViewController();
      dispatcher.registerController('plugin-a', firstController);
      ContextMenuRegistry.instance.register(
        'plugin-a',
        const PluginContextMenuItem(id: 'context', label: 'Context'),
      );
      PluginToolbarRegistry.instance.register(
        'plugin-a',
        const PluginToolbarItem(
          id: 'toolbar',
          title: 'Toolbar',
          icon: 'apps_24_regular',
        ),
      );

      await dispatcher.prepareForAppShutdown();

      expect(firstController.loadUrlCalls, 1);
      expect(ContextMenuRegistry.instance.getAll(), isEmpty);
      expect(PluginToolbarRegistry.instance.getAll(), isEmpty);
      expect(firstController.lastUrlRequest?.url?.toString(), 'about:blank');

      final lateController = _FakeWebViewController();
      dispatcher.registerController('plugin-a', lateController);

      await dispatcher.dispatchEventToPlugin(
        'plugin-a',
        'reader.current_ref_changed',
        {'currentBook': 'בראשית'},
      );

      expect(lateController.evaluateJavascriptCalls, 0);

      await dispatcher.prepareForAppRestart();
    },
  );

  // ── register / unregister ─────────────────────────────────────────────────

  _eventTests();

  _lifecycleTests();

  _instanceTests();
}
