import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/core/app_paths.dart';
import 'package:otzaria/core/messages/plugin_messages.dart';
import 'package:otzaria/plugins/bloc/plugin_system_bloc.dart';
import 'package:otzaria/plugins/bloc/plugin_system_event.dart';
import 'package:otzaria/plugins/bloc/plugin_system_state.dart';
import 'package:otzaria/plugins/models/installed_plugin.dart';
import 'package:otzaria/plugins/models/plugin_manifest.dart';
import 'package:otzaria/plugins/models/plugin_permission_grant.dart';
import 'package:otzaria/plugins/repository/plugin_registry_repository.dart';
import 'package:otzaria/plugins/services/plugin_installation_lock.dart';
import 'package:otzaria/plugins/services/plugin_installer_service.dart';
import 'package:otzaria/plugins/services/plugin_usage_tracker.dart';
import 'package:otzaria/plugins/storage/plugin_system_database.dart';
import 'package:otzaria/tools/calendar/services/calendar_alerts_client.dart';
import 'package:otzaria/tools/calendar/services/calendar_alerts_owner.dart';
import 'package:otzaria/tools/calendar/services/calendar_alerts_store.dart';
import 'package:otzaria/tools/calendar/services/notification_service.dart';

import '../../test_helpers/plugin_usage_harness.dart';
import '../../tools/calendar/support/calendar_alerts_fakes.dart';

InstalledPlugin _plugin(
  String id, {
  String? path,
  DateTime? installedAt,
}) => InstalledPlugin(
  pluginId: id,
  name: 'תוסף $id',
  version: '1.0.0',
  installPath: path ?? '/tmp/$id',
  entrypointPath: '/tmp/$id/index.html',
  enabled: true,
  pinned: true,
  manifest: PluginManifest(
    schemaVersion: 1,
    id: id,
    name: 'תוסף $id',
    version: '1.0.0',
    description: 'test',
    author: 'tester',
    homepage: '',
    entrypoint: 'index.html',
    minAppVersion: '1.0.0',
    sdkVersion: '1.x',
    permissions: const ['notifications.system'],
    networkEnabled: false,
    networkAllowlist: const [],
    toolTabTitle: 'תוסף $id',
    toolTabOrder: 100,
    defaultPinned: true,
    publishedDataTypes: const [],
  ),
  installedAt: installedAt ?? DateTime.utc(2026),
  updatedAt: DateTime.utc(2026),
);

/// התוסף תזמן התראה 7; המזהה שמור ב-KV הפנימי כמו בגשר.
class _FakeRepo implements PluginRegistryRepository {
  final plugins = {'p1': _plugin('p1'), 'p2': _plugin('p2')};
  final ids = <String, String>{'p1': '[7]', 'p2': '[99]'};
  String? failUninstallOf;

  /// הרשאה או מצב שהשתנו רגע לפני הכתיבה: המחיקה המותנית אינה מוחקת.
  bool changesDuringDelete = false;
  void Function()? beforeDelete;

  @override
  Future<InstalledPlugin?> getPlugin(String pluginId) async =>
      plugins[pluginId];
  @override
  Future<String?> getKV(String id, String ns, String key) async =>
      ns == '_internal' && key == 'notification_ids' ? ids[id] : null;
  @override
  Future<void> setKV(String id, String ns, String key, String value) async {
    if (ns == '_internal' && key == 'notification_ids') ids[id] = value;
  }

  @override
  Future<void> removeKV(String id, String ns, String key) async {
    if (ns == '_internal' && key == 'notification_ids') ids.remove(id);
  }

  @override
  Future<List<PluginPermissionGrant>> getPluginPermissions(String id) async =>
      [];
  @override
  Future<List<String>> getGrantedPermissionNames(String id) async => [];
  @override
  Future<String?> getNewTabPageOwner() async => null;

  @override
  Future<List<InstalledPlugin>> getAllPlugins() async =>
      plugins.values.toList();
  @override
  Future<bool> deletePlugin(
    InstalledPlugin approved, {
    bool Function()? isStillApproved,
    bool deleteCorrectionDrafts = false,
  }) async {
    final id = approved.pluginId;
    if (failUninstallOf == id) throw StateError('מסד נעול');
    beforeDelete?.call();
    if (changesDuringDelete || isStillApproved?.call() == false) return false;
    plugins.remove(id);
    return true;
  }

  @override
  Future<List<PluginRemoval>> getPendingRemovals() async => const [];
  @override
  Future<void> deleteRemovedPluginData(String pluginId) async {}
  @override
  Future<void> finishRemoval(String pluginId) async => ids.remove(pluginId);

  final detached = <String>[];

  @override
  Future<void> detachDevelopmentPlugin(String pluginId) async {
    detached.add(pluginId);
    plugins.remove(pluginId);
  }

  @override
  Future<List<InstalledPlugin>> getDevelopmentPlugins() async => [];
  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

/// המסלול האמיתי, בלי מסד: האיפוס בלבד מדומה.
class _StubInstaller extends PluginInstallerService {
  _StubInstaller(this.repo, CalendarAlertsClient alertsClient)
    : super(repository: repo, alertsClient: alertsClient);
  final _FakeRepo repo;

  @override
  Future<void> resetPluginData(String pluginId) async {
    repo.ids.remove(pluginId);
  }
}

void main({bool initializeNotifications = true, bool resetFirst = false}) {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('dexterous.com/flutter/local_notifications');
  final calls = <MethodCall>[];
  final cancelled = <Object?>[];
  String? failureMethod;
  Completer<void>? scheduleGate;
  late CalendarAlertsOwner owner;

  setUpAll(() async {
    final root = Directory.systemTemp.createTempSync('otzaria_uninstall_');
    AppPaths.debugOverrideDataRootPath(root.path);
    addTearDown(() {
      AppPaths.debugOverrideDataRootPath(null);
      root.deleteSync(recursive: true);
    });
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    FlutterLocalNotificationsPlatform.instance =
        MacOSFlutterLocalNotificationsPlugin();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          calls.add(call);
          if (call.method == 'zonedSchedule') await scheduleGate?.future;
          if (call.method == failureMethod) {
            throw PlatformException(code: 'unavailable');
          }
          if (call.method == 'cancel') {
            cancelled.add(call.arguments);
          }
          return true;
        });
    if (initializeNotifications) await NotificationService().init();
  });

  tearDownAll(() {
    debugDefaultTargetPlatformOverride = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });
  setUp(() {
    calls.clear();
    cancelled.clear();
    failureMethod = null;
    scheduleGate = null;
  });

  PluginSystemBloc blocFor(_FakeRepo repo) {
    final created = owner = CalendarAlertsOwner(
      store: MemoryAlertsStore(),
      notifications: NotificationService(),
      pluginIds: RegistryPluginNotificationIdStore(repo),
      pluginEvents: () async => const [],
      dedupeDuplicates: false,
    );
    final alerts = LocalCalendarAlertsClient(owner);
    final bloc = PluginSystemBloc(
      repository: repo,
      installerService: _StubInstaller(repo, alerts),
      alertsClient: alerts,
    );
    addTearDown(() async {
      await created.idle;
      created.dispose();
    });
    addTearDown(bloc.close);
    return bloc;
  }

  Future<_FakeRepo> run(
    PluginSystemEvent event, {
    _FakeRepo? repository,
  }) async {
    final repo = repository ?? _FakeRepo();
    final bloc = blocFor(repo);
    bloc.add(event);
    await expectLater(bloc.stream, emitsThrough(isA<PluginSystemLoaded>()));
    return repo;
  }

  for (final ids in <String?>[null, '[]', '["7", null]']) {
    test('בלי מזהים שלמים ($ids) אין אתחול או ביטול', () async {
      final repo = _FakeRepo();
      if (ids == null) {
        repo.ids.remove('p1');
      } else {
        repo.ids['p1'] = ids;
      }
      await run(UninstallPluginsRequested([_plugin('p1')]), repository: repo);
      expect(calls, isEmpty);
      expect(NotificationService().isInitialized, initializeNotifications);
      expect(repo.plugins.containsKey('p1'), isFalse);
      expect(repo.ids['p2'], '[99]');
    });
  }

  final events = <PluginSystemEvent>[
    UninstallPluginsRequested([_plugin('p1')]),
    const ResetPluginDataRequested('p1'),
  ];
  for (final event in resetFirst ? events.reversed : events) {
    test('${event.runtimeType} מבטל לפני מחיקת המזהים', () async {
      final wasInitialized = NotificationService().isInitialized;
      final repo = await run(event);
      expect(cancelled, [7]);
      expect(repo.ids.containsKey('p1'), isFalse);
      expect(repo.ids['p2'], '[99]');
      expect(repo.plugins.containsKey('p2'), isTrue);
      expect(calls.map((call) => call.method), ['cancel']);
      expect(NotificationService().isInitialized, wasInitialized);
    });
  }

  for (final event in events) {
    test('כשל ביטול ב-${event.runtimeType} משאיר את נתוני התוסף', () async {
      failureMethod = 'cancel';
      final repo = _FakeRepo();
      blocFor(repo).add(event);
      await pumpEventQueue();
      expect(calls.map((call) => call.method), ['cancel']);
      // ההתראות מבוטלות אחרי שהרשומה נמחקה, והמזהים נשארים לניסיון הבא.
      expect(
        repo.plugins.containsKey('p1'),
        event is ResetPluginDataRequested,
      );
      expect(repo.ids['p1'], '[7]');
      expect(repo.ids['p2'], '[99]');
    });
  }

  if (initializeNotifications) {
    test('הסרה בזמן שתזמון ראשון בדרך מבטלת גם אותו', () async {
      final repo = _FakeRepo()..ids.remove('p1');
      final bloc = blocFor(repo);
      scheduleGate = Completer<void>();
      final scheduled = owner.execute('pluginSchedule', {
        'pluginId': 'p1',
        'id': 5,
        'title': 't',
        'body': 'b',
        'at': DateTime.now().add(const Duration(hours: 2)).toIso8601String(),
      });
      await pumpEventQueue();
      expect(calls.map((call) => call.method), ['zonedSchedule']);

      bloc.add(UninstallPluginsRequested([_plugin('p1')]));
      await pumpEventQueue();
      scheduleGate!.complete();
      expect((await scheduled)['ok'], isTrue);
      await expectLater(bloc.stream, emitsThrough(isA<PluginSystemLoaded>()));

      expect(cancelled, [5]);
      expect(repo.plugins.containsKey('p1'), isFalse);
      expect(repo.ids.containsKey('p1'), isFalse);
    });
  }

  test('הסרה מרוכזת מסירה את כולם, והרשימה מתעדכנת אחרי כל אחד', () async {
    final repo = _FakeRepo();
    final bloc = blocFor(repo);
    final loaded = <List<String>>[];
    final subscription = bloc.stream.listen((state) {
      if (state is PluginSystemLoaded) {
        loaded.add([for (final p in state.plugins) p.pluginId]);
      }
    });
    addTearDown(subscription.cancel);
    final gate = Completer<void>();
    unawaited(PluginInstallationLock.run('p2', () => gate.future));
    final first = bloc.stream.firstWhere(
      (state) => state is PluginSystemLoaded,
    );
    bloc.add(UninstallPluginsRequested([_plugin('p1'), _plugin('p2')]));
    await first;
    expect(loaded.last, ['p2']);
    final emptied = bloc.stream.firstWhere(
      (state) => state is PluginSystemLoaded && state.plugins.isEmpty,
    );
    gate.complete();
    await emptied;
    expect(cancelled, [7, 99]);
    expect(loaded.last, isEmpty);
  });

  test('כשל בהסרת אחד אינו עוצר את האחרים, והרשימה מתעדכנת', () async {
    final repo = _FakeRepo()..failUninstallOf = 'p1';
    await run(
      UninstallPluginsRequested([_plugin('p1'), _plugin('p2')]),
      repository: repo,
    );
    expect(repo.plugins.keys, ['p1']);
    expect(
      PluginMessages.pluginsUninstallIncomplete(['א', 'ב']),
      'ההסרה לא הושלמה עבור:\nא\nב',
    );
  });

  for (final (change, replacement) in [
    ('עודכנה', _plugin('p1', path: '/tmp/p1-new')),
    ('הותקנה מחדש', _plugin('p1', installedAt: DateTime.utc(2027))),
  ]) {
    test('התקנה ש$change מאז האישור אינה מוסרת, ונתוניה נשארים', () async {
      final repo = _FakeRepo()..plugins['p1'] = replacement;
      await run(
        UninstallPluginsRequested([_plugin('p1'), _plugin('p2')]),
        repository: repo,
      );
      expect(repo.plugins, {'p1': replacement});
      expect(repo.ids, {'p1': '[7]'});
      expect(cancelled, [99]);
    });
  }

  test('התקנה שמסתיימת בזמן שההסרה ממתינה בתור נבדקת מחדש', () async {
    final repo = _FakeRepo();
    final bloc = blocFor(repo);
    final install = Completer<void>();
    unawaited(
      PluginInstallationLock.run('p1', () async {
        await install.future;
        repo.plugins['p1'] = _plugin('p1', path: '/tmp/p1-new');
      }),
    );
    bloc.add(UninstallPluginsRequested([_plugin('p1')]));
    await pumpEventQueue();
    expect(repo.plugins, contains('p1'));
    install.complete();
    await pumpEventQueue();
    expect(repo.plugins['p1']?.installPath, '/tmp/p1-new');
    expect(cancelled, isEmpty);
  });

  test('מחיקה שבוטלה ברגע האחרון משאירה את התוסף', () async {
    final repo = _FakeRepo()..changesDuringDelete = true;
    await run(
      UninstallPluginsRequested([_plugin('p2')]),
      repository: repo,
    );
    expect(repo.plugins, contains('p2'));
  });

  test('תוסף פיתוח מנותק באותה הסרה ובלי למחוק קבצים', () async {
    final repo = _FakeRepo()
      ..plugins['p1'] = usagePlugin('p1', sourceType: 'development');
    await run(
      UninstallPluginsRequested([repo.plugins['p1']!, _plugin('p2')]),
      repository: repo,
    );
    expect(repo.detached, ['p1']);
    expect(repo.plugins, isEmpty);
  });

  test('שימוש עד רגע המחיקה מבטל את ההסרה, וההתראות נשארות', () async {
    final previous = PluginUsageTracker.instance;
    addTearDown(() => PluginUsageTracker.instance = previous);
    final repo = _FakeRepo()..plugins['p1'] = usagePlugin('p1');
    final harness = PluginUsageHarness(plugins: [repo.plugins['p1']!])
      ..useAppFor(31);
    PluginUsageTracker.instance = harness.tracker;
    repo.beforeDelete = () => harness.tracker.recordUse('p1');
    await run(
      UninstallPluginsRequested([repo.plugins['p1']!], onlyIfUnused: true),
      repository: repo,
    );
    expect(cancelled, isEmpty);
    expect(repo.ids['p1'], '[7]');
    expect(repo.plugins, contains('p1'));
  });

  test('הסרה מההודעה מדלגת על מי שנעשה בו שימוש מאז', () async {
    final previous = PluginUsageTracker.instance;
    addTearDown(() => PluginUsageTracker.instance = previous);
    // בלי הרשאת התראות: תוסף שמתריע מעצמו אינו נחשב שאינו בשימוש.
    final repo = _FakeRepo()
      ..plugins['p1'] = usagePlugin('p1')
      ..plugins['p2'] = usagePlugin('p2');
    final harness = PluginUsageHarness(plugins: repo.plugins.values.toList())
      ..useAppFor(31);
    PluginUsageTracker.instance = harness.tracker;
    final approved = repo.plugins.values.toList();
    harness.tracker.recordUse('p1');
    await run(
      UninstallPluginsRequested(approved, onlyIfUnused: true),
      repository: repo,
    );
    expect(repo.plugins.keys, ['p1']);
  });

  test('הסרה מעורבת מגינה על תוסף שנפתח בחלון אחר עד רגע המחיקה', () async {
    final previous = PluginUsageTracker.instance;
    addTearDown(() => PluginUsageTracker.instance = previous);
    final repo = _FakeRepo()
      ..plugins['p1'] = usagePlugin('p1')
      ..plugins['p2'] = usagePlugin('p2');
    final harness = PluginUsageHarness(plugins: repo.plugins.values.toList())
      ..useAppFor(31);
    PluginUsageTracker.instance = harness.tracker;
    harness.tracker.recordUse('p2');
    repo.beforeDelete = () => harness.tracker.recordUse('p1');

    await run(
      UninstallPluginsRequested(
        repo.plugins.values.toList(),
        onlyIfUnused: true,
        chosenInUse: const {'p2'},
      ),
      repository: repo,
    );

    expect(repo.plugins.keys, ['p1']);
    expect(repo.ids['p1'], '[7]');
  });

  test('כל מזהי התוסף מבוטלים בלי לגעת בתוסף אחר', () async {
    final repo = _FakeRepo()..ids['p1'] = '[7,11]';
    await run(UninstallPluginsRequested([_plugin('p1')]), repository: repo);
    expect(cancelled, [7, 11]);
    expect(repo.ids['p2'], '[99]');
  });

  test('אתחול רגיל שומר על בקשת ההרשאות', () async {
    await NotificationService().init();
    final settings =
        calls.firstWhere((call) => call.method == 'initialize').arguments
            as Map;
    for (final permission in ['Sound', 'Badge', 'Alert']) {
      expect(settings['request${permission}Permission'], isTrue);
    }
    expect(NotificationService().isInitialized, isTrue);
    expect(NotificationService().hasPermissions, isTrue);
  });
}
