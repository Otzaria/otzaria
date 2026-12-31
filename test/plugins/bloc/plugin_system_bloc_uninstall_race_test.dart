import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/core/app_paths.dart';
import 'package:otzaria/plugins/bloc/plugin_system_bloc.dart';
import 'package:otzaria/plugins/bloc/plugin_system_event.dart';
import 'package:otzaria/plugins/bloc/plugin_system_state.dart';
import 'package:otzaria/plugins/models/installed_plugin.dart';
import 'package:otzaria/plugins/models/plugin_valid_permissions.dart';
import 'package:otzaria/plugins/repository/plugin_registry_repository.dart';
import 'package:otzaria/plugins/services/plugin_installer_service.dart';
import 'package:otzaria/plugins/services/plugin_tab_closures.dart';
import 'package:otzaria/plugins/services/plugin_usage_tracker.dart';
import 'package:otzaria/plugins/storage/plugin_system_database.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/tools/calendar/services/calendar_alerts_store.dart';
import 'package:path/path.dart' as p;

import '../../helpers/memory_settings_cache.dart';
import '../../test_helpers/plugin_usage_harness.dart';
import '../../tools/calendar/support/calendar_alerts_fakes.dart';

const _id = 'test.removal.race';
const _idsKey = RegistryPluginNotificationIdStore.key;

/// מסד אמיתי, עם נקודת עצירה בין הקריאה האחרונה של ההסרה לכתיבה שלה.
class _Repository extends PluginRegistryRepository {
  void Function()? afterRead;
  void Function()? beforeInstall;

  @override
  Future<List<PluginRemoval>> getPendingRemovals() {
    beforeInstall?.call();
    return super.getPendingRemovals();
  }

  @override
  Future<InstalledPlugin?> getPlugin(String pluginId) async {
    final plugin = await super.getPlugin(pluginId);
    afterRead?.call();
    return plugin;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory root;
  late _Repository repository;
  late FakeAlertsClient alerts;
  late PluginUsageHarness usage;
  late PluginTabClosures closures;
  late InstalledPlugin plugin;
  late PluginUsageTracker previousTracker;
  final db = PluginSystemDatabase.instance;
  final other = PluginRegistryRepository();

  setUpAll(() async {
    root = await Directory.systemTemp.createTemp('otzaria_removal_race_');
    AppPaths.debugOverrideDataRootPath(root.path);
    await Settings.init(cacheProvider: MemorySettingsCache());
  });

  tearDownAll(() async {
    db.openDatabase?.close();
    AppPaths.debugOverrideDataRootPath(null);
    await root.delete(recursive: true);
  });

  setUp(() async {
    repository = _Repository();
    alerts = FakeAlertsClient();
    // היומן נכתב במסד התוספים באותה טרנזקציה של ההסרה (#7883).
    (await db.database).execute('DELETE FROM plugin_tab_closure');
    closures = PluginTabClosures();
    // כמו בעלייה: היומן נקרא לפני ההחלטות של התהליך.
    await closures.ensureLoaded();
    final dir = Directory(p.join(root.path, 'install-$_id'));
    await File(p.join(dir.path, 'index.html')).create(recursive: true);
    plugin = usagePlugin(_id, installPath: dir.path);
    await repository.savePluginWithPermissions(plugin, const {});
    await repository.setKV(_id, 'notes', 'k', '"v"');
    await repository.setKV(_id, '_internal', _idsKey, '[7]');
    previousTracker = PluginUsageTracker.instance;
    usage = PluginUsageHarness(plugins: [plugin])..useAppFor(31);
    PluginUsageTracker.instance = usage.tracker;
  });

  tearDown(() async {
    repository.afterRead = null;
    PluginUsageTracker.instance = previousTracker;
    await db.deletePlugin(_id);
    await db.finishPluginRemoval(_id);
    for (final group in await other.getPluginGroups()) {
      await other.deletePluginGroup(group.id);
    }
  });

  PluginSystemBloc newBloc([PluginRegistryRepository? repo]) {
    final bloc = PluginSystemBloc(
      repository: repo ?? repository,
      alertsClient: alerts,
      tabClosures: closures,
    );
    addTearDown(bloc.close);
    return bloc;
  }

  Future<void> remove(
    PluginSystemBloc bloc, {
    bool onlyIfUnused = true,
  }) async {
    final settled = bloc.stream.firstWhere((s) => s is PluginSystemLoaded);
    bloc.add(UninstallPluginsRequested([plugin], onlyIfUnused: onlyIfUnused));
    await settled.timeout(const Duration(seconds: 20));
  }

  /// מחזיק את תור הכתיבה של המסד תפוס, ומריץ את [meanwhile] בזמן ההמתנה.
  void occupyWriteQueue(FutureOr<void> Function() meanwhile) {
    unawaited(
      PluginRegistryRepository().reorderPlugins([
        for (var i = 0; i < 20000; i++) 'none.$i',
      ]),
    );
    Timer.run(meanwhile);
  }

  File installed() => File(p.join(plugin.installPath, 'index.html'));

  Future<int> rows() async {
    final connection = await db.database;
    return [
      for (final table in [
        'plugin_installation',
        'plugin_group_member',
        'plugin_permission_grant',
        'plugin_kv_store',
        'plugin_published_record',
        'plugin_runtime_log',
        'plugin_removal',
      ])
        connection.select('SELECT 1 FROM $table WHERE plugin_id = ?', [
          _id,
        ]).length,
    ].fold<int>(0, (sum, count) => sum + count);
  }

  Future<void> waitForCleanup() async {
    for (var i = 0; i < 50 && await rows() > 0; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
  }

  /// אין מצב ביניים: או שהתוסף נשאר עם הכול, או שלא נשאר ממנו דבר.
  Future<bool> survivedWhole() async {
    final row = await PluginRegistryRepository().getPlugin(_id);
    final cancelled = alerts.sent.contains('pluginCancelAll');
    if (row == null) {
      expect(await rows(), 0);
      expect(installed().existsSync(), isFalse);
      expect(cancelled, isTrue);
      return false;
    }
    expect(await repository.getKV(_id, 'notes', 'k'), '"v"');
    expect(installed().existsSync(), isTrue);
    expect(cancelled, isFalse);
    expect(await repository.getPendingRemovals(), isEmpty);
    return true;
  }

  test('הסרה בלי הפרעה אינה משאירה דבר', () async {
    await remove(newBloc());
    expect(await survivedWhole(), isFalse);
  });

  test('שימוש בזמן ההמתנה למסד משאיר את התוסף, נתוניו והתראותיו', () async {
    repository.afterRead = () {
      repository.afterRead = null;
      occupyWriteQueue(() => usage.tracker.recordUse(_id));
    };
    await remove(newBloc());
    expect(await survivedWhole(), isTrue);
    expect(closures.entries, isEmpty);
  });

  test('השבתה שקראה את הרשומה לפני המחיקה אינה מחזירה אותה', () async {
    final otherWindow = _HeldRepository();
    newBloc(otherWindow).add(const DisablePluginRequested(_id));
    await otherWindow.read.future;
    await remove(newBloc(), onlyIfUnused: false);
    otherWindow.resume.complete();
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(await survivedWhole(), isFalse);
    expect(closures.entries.map((entry) => entry.kind), [
      PluginTabClosureKind.remove,
    ]);
  });

  final writers = <String, FutureOr<void> Function()>{
    'שימוש': () => usage.tracker.recordUse(_id),
    'השבתה': () => other.saveEnabledChoice(_id, false),
    'הפעלה': () => other.saveEnabledChoice(_id, true),
    'רשומה ישנה': () => other.savePlugin(plugin.copyWith(enabled: false)),
    'הרשאה': () => other.setPermission(_id, 'reader.open', true),
    'ריצה ברקע': () => other.setPermission(_id, 'app.run_on_startup', true),
    'הצמדה': () => other.updateNavRailPinState(_id, true),
    'הסתרה': () => other.updateShowInTools(_id, false),
    'סידור': () => other.reorderPlugins([_id]),
    'קבוצה': () => other.createPluginGroup('קבוצה', [_id]),
    'נתונים': () => other.setKV(_id, 'notes', 'late', '1'),
    'רשימת נתונים': () =>
        other.updateKVStringList(_id, 'notes', 'list', 'x', include: true),
    'רשומת לוח': () =>
        other.publishRecord(_id, 'calendar.event', 's', 'k', '{}', null),
    'יומן': () => db.writeLog(_id, 'info', 'late'),
  };
  for (final MapEntry(key: name, value: write) in writers.entries) {
    // מה ששולל את ההסרה עד רגע המחיקה; השאר נמחק עם התוסף.
    final keeps = ['שימוש', 'השבתה', 'רשומה ישנה'].contains(name);
    for (final stage in ['לפני', 'בקריאה', 'בתור', 'אחרי המחיקה', 'בסוף']) {
      test('$name $stage: אין מצב ביניים', () async {
        final settled = Completer<void>();
        Future<void> run() async {
          await write();
          settled.complete();
        }

        final bloc = newBloc();
        switch (stage) {
          case 'לפני':
            await run();
          case 'בקריאה':
            repository.afterRead = () {
              repository.afterRead = null;
              unawaited(run());
            };
          case 'בתור':
            repository.afterRead = () {
              repository.afterRead = null;
              occupyWriteQueue(run);
            };
          case 'אחרי המחיקה':
            alerts.onSend = (op) {
              if (op == 'pluginCancelAll') unawaited(run());
            };
        }
        await remove(bloc);
        if (stage == 'בסוף') await run();
        await settled.future;
        await Future<void>.delayed(const Duration(milliseconds: 20));
        final survived = await survivedWhole();
        // כתיבה שמתחילה מיד אחרי הקריאה רשאית להגיע לפני המחיקה או אחריה.
        if (stage == 'לפני' || stage == 'בתור' && name == 'שימוש') {
          expect(survived, keeps);
        }
        if (stage == 'אחרי המחיקה' || stage == 'בסוף') {
          expect(survived, isFalse);
        }
      });
    }
  }

  test('סגירת החלון באמצע ההסרה אינה עוצרת אותה', () async {
    final bloc = newBloc();
    final cancelling = Completer<void>();
    alerts.onSend = (op) async {
      if (op != 'pluginCancelAll') return;
      cancelling.complete();
      await Future<void>.delayed(const Duration(milliseconds: 30));
    };
    bloc.add(UninstallPluginsRequested([plugin]));
    await cancelling.future;
    await bloc.close();
    await waitForCleanup();
    expect(await survivedWhole(), isFalse);
  });

  test('חלון שנטען בזמן ההסרה אינו נשאר עם התוסף', () async {
    final loading = _HeldRepository(holdList: true);
    final bloc = newBloc(loading)..add(LoadPlugins());
    await loading.read.future;
    await remove(newBloc());
    loading.resume.complete();
    await bloc.stream
        .firstWhere((s) => s is PluginSystemLoaded && s.plugins.isEmpty)
        .timeout(const Duration(seconds: 5));
  });

  test('השבתה והצמדה בזמן עדכון אינן נדרסות', () async {
    final update = await Directory(p.join(root.path, 'update')).create();
    for (var i = 0; i < 50; i++) {
      await File(p.join(update.path, 'f$i')).create();
    }
    var changed = false;
    repository.beforeInstall = () => Timer.run(() async {
      await other.saveEnabledChoice(_id, false);
      await other.updateNavRailPinState(_id, true);
      changed = true;
    });
    await PluginInstallerService(
      repository: repository,
      alertsClient: alerts,
    ).finalizeInstall(
      update.path,
      plugin.manifest,
      grantedPermissions: {
        for (final permission in effectiveManifestPermissions(
          plugin.manifest.permissions,
        ))
          permission: true,
      },
    );
    expect(changed, isTrue);
    final row = (await other.getPlugin(_id))!;
    expect(row.installPath, isNot(plugin.installPath));
    expect((row.enabled, row.pinnedToNavRail), (false, true));
  });

  group('הסרה שנקטעה', () {
    Future<void> restartApp() async {
      final bloc = newBloc();
      final loaded = bloc.stream.firstWhere((s) => s is PluginSystemLoaded);
      bloc.add(LoadPlugins());
      await loaded;
      await waitForCleanup();
    }

    test('סגירה מיד אחרי המחיקה: ההפעלה הבאה משלימה את השאר', () async {
      expect(await repository.deletePlugin(plugin), isTrue);
      expect(await repository.getKV(_id, 'notes', 'k'), '"v"');
      expect(installed().existsSync(), isTrue);
      // מחיקת הנתונים התחילה ונקטעה: התיקייה כבר נותקה מהתוסף.
      final data = Directory(await AppPaths.getPluginDataPath(_id));
      final detached = Directory(
        p.join(data.parent.path, '.delete-$_id-x', 'contents'),
      );
      await detached.create(recursive: true);
      await restartApp();
      expect(await survivedWhole(), isFalse);
      expect(detached.parent.existsSync(), isFalse);
    });

    test('ביטול התראות שנכשל מושלם בהפעלה הבאה', () async {
      alerts.failure = 'unavailable';
      await remove(newBloc());
      expect(await repository.getPlugin(_id), isNull);
      // רק המזהים של ההתראות נשארו, כדי שיהיה לפי מה לבטל.
      expect(await repository.getKV(_id, 'notes', 'k'), isNull);
      expect(await repository.getKV(_id, '_internal', _idsKey), '[7]');
      alerts
        ..failure = null
        ..sent.clear();
      await restartApp();
      expect(await survivedWhole(), isFalse);
    });

    test('התקנה חוזרת ממתינה לניקוי ואפשר לנסות שוב', () async {
      await repository.deletePlugin(plugin);
      alerts.failure = 'unavailable';
      final installer = PluginInstallerService(
        repository: repository,
        alertsClient: alerts,
      );
      Future<void> reinstall() async {
        final stage = await root.createTemp('reinstall-');
        await File(p.join(stage.path, 'index.html')).create();
        await installer.finalizeInstall(
          stage.path,
          plugin.manifest,
          grantedPermissions: {
            for (final permission in effectiveManifestPermissions(
              plugin.manifest.permissions,
            ))
              permission: true,
          },
        );
      }

      await expectLater(reinstall(), throwsA(isA<PluginRemovalUnfinished>()));
      expect(await repository.getPlugin(_id), isNull);
      expect(await repository.getPendingRemovals(), hasLength(1));
      expect(await repository.getKV(_id, '_internal', _idsKey), '[7]');
      alerts.failure = null;
      await reinstall();
      expect(await repository.getPlugin(_id), isNotNull);
      expect(await repository.getPendingRemovals(), isEmpty);
      expect(await repository.getKV(_id, '_internal', _idsKey), isNull);
    });

    test('התקנה חדשה אינה יורשת נתונים, וההשלמה אינה נוגעת בה', () async {
      await repository.deletePlugin(plugin);
      final fresh = usagePlugin(
        _id,
        installPath: p.join(root.path, 'fresh'),
        installedAt: DateTime(2027),
      );
      await File(p.join(fresh.installPath, 'index.html')).create(
        recursive: true,
      );
      await other.savePluginWithPermissions(fresh, const {});
      expect(await other.getKV(_id, 'notes', 'k'), isNull);
      // ההתראה שעוד לא בוטלה עוברת להתקנה החדשה, שיכולה לבטל אותה.
      expect(await other.getKV(_id, '_internal', _idsKey), '[7]');
      await other.setKV(_id, 'notes', 'k', '"new"');
      await restartApp();
      expect(alerts.sent, isNot(contains('pluginCancelAll')));
      expect((await other.getPlugin(_id))?.installPath, fresh.installPath);
      expect(await other.getKV(_id, 'notes', 'k'), '"new"');
      expect(Directory(fresh.installPath).existsSync(), isTrue);
      expect(await other.getPendingRemovals(), isEmpty);
    });
  });
}

/// חלון אחר, שנעצר מיד אחרי הקריאה הראשונה שלו.
class _HeldRepository extends PluginRegistryRepository {
  _HeldRepository({this.holdList = false});
  final bool holdList;

  final read = Completer<void>();
  final resume = Completer<void>();

  @override
  Future<InstalledPlugin?> getPlugin(String pluginId) async {
    final plugin = await super.getPlugin(pluginId);
    if (!holdList) await _hold();
    return plugin;
  }

  @override
  Future<List<InstalledPlugin>> getAllPlugins() async {
    final plugins = await super.getAllPlugins();
    if (holdList) await _hold();
    return plugins;
  }

  Future<void> _hold() async {
    if (read.isCompleted) return;
    read.complete();
    await resume.future;
  }
}
