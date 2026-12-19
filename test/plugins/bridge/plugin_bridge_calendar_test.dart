import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/core/app_paths.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/plugins/bridge/plugin_bridge_handler.dart';
import 'package:otzaria/plugins/storage/plugin_system_database.dart';
import 'package:otzaria/plugins/bridge/plugin_bridge_adapter.dart';
import 'package:otzaria/plugins/models/installed_plugin.dart';
import 'package:otzaria/plugins/models/plugin_manifest.dart';
import 'package:otzaria/plugins/repository/plugin_registry_repository.dart';
import 'package:otzaria/tools/calendar/bloc/calendar_cubit.dart';

import '../../test_helpers/memory_cache_provider.dart';

class _PendingRegistry extends PluginRegistryRepository {
  final checking = Completer<void>();
  final grant = Completer<bool>();

  @override
  Future<bool?> getPermission(String pluginId, String permission) {
    checking.complete();
    return grant.future;
  }
}

class _Calendar extends Fake implements CalendarCubit {
  @override
  final state = CalendarState.initial();
}

class _CalendarDependencies extends Fake implements PluginBridgeDependencies {
  @override
  final calendarCubit = _Calendar();

  int dismissedPageDialogs = 0;

  @override
  void Function() get dismissPageDialog => () {
    dismissedPageDialogs++;
  };
}

void main() {
  late PluginBridgeAdapter adapter;
  late _CalendarDependencies dependencies;

  setUp(() {
    const id = 'test.calendar';
    dependencies = _CalendarDependencies();
    adapter = PluginBridgeAdapter(
      InstalledPlugin(
        pluginId: id,
        name: 'Calendar Test',
        version: '1.0.0',
        installPath: '/',
        entrypointPath: 'index.html',
        enabled: true,
        pinned: false,
        manifest: PluginManifest.fromJson({
          'schemaVersion': 1,
          'id': id,
          'name': 'Calendar Test',
          'version': '1.0.0',
          'entrypoint': 'index.html',
          'permissions': ['calendar.read'],
        }),
        installedAt: DateTime(2026),
        updatedAt: DateTime(2026),
      ),
      dependencies: dependencies,
    );
    addTearDown(adapter.dispose);
  });

  // ה-isolate הנבדק לא אתחל את מסד אזורי הזמן: החישוב חייב לרוץ ב-isolate משלו.
  test('computes daily times for a city off the calling isolate', () async {
    final times = await adapter.execute('calendar', 'getDailyTimes', {
      'date': '2026-06-15',
      'city': 'ירושלים',
    }) as Map<String, String>;

    // ירושלים ב-15.6.2026 (שעון קיץ): הנץ ~05:33, שקיעה ~19:50. הערכים
    // עטופים בסימוני כיווניות ולכן מושווים לפי השעה בלבד.
    String hour(String key) =>
        times[key]!.replaceAll(RegExp(r'[^0-9:]'), '').substring(0, 2);
    expect(hour('sunrise'), '05');
    expect(hour('sunset'), '19');
    expect(times.keys, containsAll(['sunrise', 'sunset', 'chatzos']));
  });

  test(
    'drops a queued calendar query when the plugin page changes',
    () async {
      final future = adapter.execute('calendar', 'getHalachicTimes', {
        'date': '2026-06-15',
        'city': 'ירושלים',
      });
      adapter.releaseBookContentPage();
      expect(dependencies.dismissedPageDialogs, 1);

      await expectLater(
        future,
        throwsA(
          isA<Exception>().having(
            (error) => error.toString(),
            'message',
            contains('error.unavailable'),
          ),
        ),
      );
    },
  );

  test('drops calendar results after permission is revoked', () async {
    final future = adapter.execute('calendar', 'getDailyTimes', {
      'date': '2026-06-15',
      'city': 'ירושלים',
    });
    // נותנים לחישוב לצאת ל-isolate לפני ביטול ההרשאה.
    await Future<void>.delayed(Duration.zero);
    PluginRegistryRepository.revokePendingFileAccess(adapter.plugin.pluginId);

    await expectLater(
      future,
      throwsA(
        isA<Exception>().having(
          (error) => error.toString(),
          'message',
          contains('error.permission_denied'),
        ),
      ),
    );
  });

  for (final kind in ['direct', 'atomic', 'unchanged']) {
    test(
      'keeps permission generation across $kind replacement',
      () async {
        TestWidgetsFlutterBinding.ensureInitialized();
        final temp = await Directory.systemTemp.createTemp('plugin_calendar_');
        await Settings.init(cacheProvider: MemoryCacheProvider());
        AppPaths.debugOverrideDataRootPath(temp.path);
        addTearDown(() async {
          await PluginSystemDatabase.instance.close();
          AppPaths.debugOverrideDataRootPath(null);
          await temp.delete(recursive: true);
        });

        final plugin = adapter.plugin;
        final registry = _PendingRegistry();
        const permission = 'calendar.read';
        await registry.createPluginWithPermissions(plugin, {permission: true});
        final handler = PluginBridgeHandler(
          plugin,
          adapter: adapter,
          registry: registry,
        );
        final result = handler.handleRpcForTesting([
          {
            'method': 'calendar.getDailyTimes',
            'payload': {'date': '2026-06-15', 'city': 'ירושלים'},
          },
        ]);
        await registry.checking.future;
        switch (kind) {
          case 'direct':
            await registry.setPermission(plugin.pluginId, permission, false);
            await registry.setPermission(plugin.pluginId, permission, true);
          case 'atomic':
            await registry.savePluginWithPermissions(plugin, {});
            await registry.savePluginWithPermissions(plugin, {
              permission: true,
            });
          case 'unchanged':
            await registry.savePluginWithPermissions(plugin, {
              permission: true,
            });
        }
        registry.grant.complete(true);

        final response = await result as Map;
        if (kind == 'unchanged') {
          expect(response['success'], isTrue);
          expect(response['data'], isNotEmpty);
        } else {
          expect(
            response['error'],
            containsPair('code', 'error.permission_denied'),
          );
        }
      },
    );
  }

  test('maps an unknown timezone to invalid params', () async {
    await expectLater(
      adapter.execute('calendar', 'getDailyTimes', {
        'lat': 31.7784,
        'lng': 35.2066,
        'timezone': 'No/Such_Zone',
      }),
      throwsA(
        isA<Exception>().having(
          (error) => error.toString(),
          'message',
          contains('Unknown timezone'),
        ),
      ),
    );
  });
}
