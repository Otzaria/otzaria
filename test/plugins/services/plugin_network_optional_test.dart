import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:otzaria/plugins/bloc/plugin_system_state.dart';
import 'package:otzaria/plugins/models/installed_plugin.dart';
import 'package:otzaria/plugins/models/plugin_manifest.dart';
import 'package:otzaria/plugins/models/plugin_network_permission_mode.dart';
import 'package:otzaria/plugins/repository/plugin_registry_repository.dart';
import 'package:otzaria/plugins/services/plugin_extended_validator.dart';
import 'package:otzaria/plugins/services/plugin_network_access_resolver.dart';
import 'package:otzaria/plugins/services/plugin_network_gate.dart';
import 'package:otzaria/plugins/services/plugin_network_policy.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:otzaria/tools/tool_catalog_entry.dart';

import '../../helpers/memory_settings_cache.dart';

/// מניפסט מ-JSON, כמו שהוא נקרא מקובץ התוסף.
Map<String, dynamic> _json(String id, {Map<String, dynamic>? network}) => {
  'schemaVersion': 1,
  'id': id,
  'name': id,
  'version': '1.0.0',
  'entrypoint': 'index.html',
  'minAppVersion': '0.9.99',
  'permissions': ['network.access', 'network.localhost'],
  'network': ?network,
};

InstalledPlugin _plugin(
  String id, {
  Map<String, dynamic>? network,
  bool networkAccessGranted = true,
}) => InstalledPlugin(
  pluginId: id,
  name: id,
  version: '1.0.0',
  installPath: '/plugins/$id',
  entrypointPath: 'index.html',
  enabled: true,
  pinned: false,
  networkAccessGranted: networkAccessGranted,
  manifest: PluginManifest.fromJson(_json(id, network: network)),
  installedAt: DateTime(2026, 1, 1),
  updatedAt: DateTime(2026, 1, 1),
);

class _FakeRegistry implements PluginRegistryRepository {
  _FakeRegistry([this.granted]);

  /// null = כל ההרשאות ניתנו.
  final Set<String>? granted;

  @override
  Future<bool?> getPermission(String pluginId, String permission) async =>
      granted?.contains(permission) ?? true;

  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

const _remote = 'https://api.example.com/v1';
// יעד מקומי: אינו תלוי ברשימת ההיתר הרשמית מהרשת.
const _local = '127.0.0.1';
const _optional = {
  'enabled': true,
  'required': false,
  'allowlist': [_remote, _local],
};
const _required = {
  'enabled': true,
  'allowlist': [_remote],
};

void main() {
  setUp(() async {
    await Settings.init(cacheProvider: MemorySettingsCache());
    PluginNetworkPermissionMode.debugSetAppVersion('0.9.99');
  });
  tearDown(() => PluginNetworkPermissionMode.debugSetAppVersion(null));

  group('issue #7283 network.required במניפסט', () {
    test('ברירת המחדל true, ו-false נשמר בסבב JSON', () {
      final byDefault = PluginManifest.fromJson(
        _json('p.req', network: _required),
      );
      final optional = PluginManifest.fromJson(
        _json('p.opt', network: _optional),
      );
      expect(byDefault.toJson()['network'], containsPair('required', true));
      expect(optional.toJson()['network'], containsPair('required', false));
      final roundTrip = PluginManifest.fromJson(optional.toJson());
      expect(roundTrip.toJson()['network'], containsPair('required', false));
    });

    test('ערך שאינו בוליאני הוא שגיאת ולידציה', () {
      final json = _json(
        'p.bad',
        network: {
          'enabled': true,
          'required': 'no',
          'allowlist': [_remote],
        },
      );
      final report = PluginExtendedValidator.validate(
        manifest: PluginManifest.fromJson(json),
        manifestJson: json,
        directoryPath: null,
      );
      expect(report.errors, contains(contains('network.required')));
    });
  });

  test('issue #7283 במצב מנותק תוסף שהרשת אופציונלית לו נשאר בכלים', () {
    final plugins = [
      _plugin('p.req', network: _required),
      _plugin('p.opt', network: _optional),
      _plugin('p.none'),
    ];
    final offline = buildToolCatalog(
      hiddenBuiltInToolIds: const {},
      isOfflineMode: true,
      pluginState: PluginSystemLoaded(plugins),
    ).map((e) => e.toolId);
    expect(offline, isNot(contains('p.req')));
    expect(offline, contains('p.opt'));
    expect(offline, contains('p.none'));
  });

  group('issue #7283 במצב מנותק תוסף אינו ניגש לאינטרנט', () {
    final manifest = PluginManifest.fromJson(
      _json('p.opt', network: _optional),
    );

    Future<PluginNetworkDecision> decide(
      String url, {
      Set<String>? granted,
    }) => evaluatePluginNetworkAccess(
      uri: Uri.parse(url),
      pluginId: 'p.opt',
      manifest: manifest,
      registry: _FakeRegistry(granted),
    );

    Future<PluginNetworkPolicy> policy({Set<String>? granted}) =>
        resolvePluginNetworkPolicy(
          pluginId: 'p.opt',
          manifest: manifest,
          registry: _FakeRegistry(granted),
        );

    late Completer<void> allowlistRequested;
    late Completer<void> allowlistReady;
    setUp(() {
      allowlistRequested = Completer<void>();
      allowlistReady = Completer<void>();
      final client = MockClient((_) async {
        allowlistRequested.complete();
        await allowlistReady.future;
        return http.Response(
          _remote,
          200,
          headers: const {'content-type': 'text/plain'},
        );
      });
      final previous = PluginNetworkAccessResolver.instance;
      PluginNetworkAccessResolver.instance = PluginNetworkAccessResolver(
        client: client,
      );
      addTearDown(() {
        PluginNetworkAccessResolver.instance = previous;
        client.close();
      });
    });

    test('כיבוי והדלקת מצב מנותק משנים גישה ליעד מאושר', () async {
      allowlistReady.complete();
      expect(await decide('$_remote/items'), PluginNetworkDecision.allowed);
      expect((await policy()).prefixes, [_remote]);

      await Settings.setValue<bool>(SettingsRepository.keyOfflineMode, true);
      expect(await decide('$_remote/items'), PluginNetworkDecision.offlineMode);
      expect((await policy()).prefixes, isEmpty);

      await Settings.setValue<bool>(SettingsRepository.keyOfflineMode, false);
      expect(await decide('$_remote/items'), PluginNetworkDecision.allowed);
      expect((await policy()).prefixes, [_remote]);
    });

    test('מעבר למנותק בזמן טעינת רשימת ההיתר חוסם את הבקשה', () async {
      final decision = decide('$_remote/items');
      await allowlistRequested.future;
      await Settings.setValue<bool>(SettingsRepository.keyOfflineMode, true);
      allowlistReady.complete();
      expect(await decision, PluginNetworkDecision.offlineMode);
    });

    // כמו ב-dev: מצב מנותק מסתיר רק תוסף עם network.access, ותוסף שיש לו
    // רק network.localhost ממשיך לפנות לשירות המקומי שלו.
    test('מנותק: שירות מקומי (network.localhost) נשאר זמין', () async {
      await Settings.setValue<bool>(SettingsRepository.keyOfflineMode, true);
      const localOnly = {'network.localhost'};
      expect(
        await decide('http://$_local:8080/api', granted: localOnly),
        PluginNetworkDecision.allowed,
      );
      expect((await policy(granted: localOnly)).loopbackHosts, [_local]);
    });
  });
}
