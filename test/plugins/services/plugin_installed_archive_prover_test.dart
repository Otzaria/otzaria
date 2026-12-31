import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:otzaria/plugins/bloc/plugin_updates_cubit.dart';
import 'package:otzaria/plugins/models/installed_plugin.dart';
import 'package:otzaria/plugins/models/plugin_manifest.dart';
import 'package:otzaria/plugins/models/plugin_store_trust.dart';
import 'package:otzaria/plugins/services/plugin_download_service.dart';
import 'package:otzaria/plugins/services/plugin_trust_store.dart';
import 'package:otzaria/plugins/services/plugin_update_check_service.dart';
import 'package:path/path.dart' as p;

import 'plugin_trust_token_test_support.dart';
import 'plugin_update_check_service_test.dart' show buildPlugin;

void main() {
  final genuine = buildPlugin(pluginId: 'org.a');
  final files = {
    'manifest.json': jsonEncode(genuine.manifest.toJson()),
    'js/app.js': 'run()',
  };
  late Directory root;
  late List<int> archive;
  late String sha;
  late PluginTrustStore store;
  late List<Uri> downloads;
  late bool networkAllowed;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('prover_test_');
    addTearDown(() => root.delete(recursive: true));
    final zip = Archive();
    for (final MapEntry(key: name, value: text) in files.entries) {
      zip.addFile(ArchiveFile.bytes(name, utf8.encode(text)));
    }
    archive = ZipEncoder().encode(zip);
    sha = sha256.convert(archive).toString();
    store = PluginTrustStore(
      reader: () => null,
      writer: (_) async {},
      publicKey: testTrustPublicKey,
    );
    downloads = [];
    networkAllowed = true;
  });

  /// מריץ בדיקת חנות על התקנה שקבציה [installed] ואין לה ארכיון רשום.
  Future<PluginTrustMark> check(
    Map<String, String> installed, {
    String? tokenSha,
    int status = 200,
    InstalledPlugin? row,
    void Function()? onDownload,
  }) async {
    for (final MapEntry(key: name, value: text) in installed.entries) {
      final file = File(p.join(root.path, name));
      await file.create(recursive: true);
      await file.writeAsString(text);
    }
    final plugin = (row ?? genuine).copyWith(installPath: root.path);
    final cubit = PluginUpdatesCubit(
      service: PluginUpdateCheckService(
        client: MockClient(
          (_) async => http.Response(
            jsonEncode({
              'updates': [
                {
                  'uid': 'org.a',
                  'id': 'abc123',
                  'hasUpdate': false,
                  'trustToken': signTestTrustToken(
                    uid: 'org.a',
                    sha256: tokenSha ?? sha,
                    isVerified: true,
                    iat: 5,
                  ),
                },
              ],
            }),
            200,
          ),
        ),
        updatesAllowedReader: () => networkAllowed,
      ),
      appVersionLoader: () async => '0.9.98',
      trustStore: store,
      readPlugin: (_) async => plugin,
      downloadServiceFactory: () => PluginDownloadService(
        client: MockClient((request) async {
          downloads.add(request.url);
          onDownload?.call();
          return http.Response.bytes(archive, status);
        }),
      ),
    );
    addTearDown(cubit.close);
    await cubit.ensureChecked([plugin]);
    await cubit.pendingProofs;
    await pumpEventQueue();
    return cubit.state.trustMarkFor(plugin);
  }

  test('קבצים זהים לארכיון החתום → התוסף מסומן ונרשם', () async {
    expect(await check(files), PluginTrustMark.verified);
    expect(downloads, [
      Uri.parse('https://otzaria.org/api/plugins/abc123@1.0.0/download'),
    ]);
    expect(store.artifactOf('org.a')!.sha256, sha);
  });

  test('קובץ ששונה, נוסף או חסר → אין סימון ואין הורדה חוזרת', () async {
    for (final installed in [
      {...files, 'js/app.js': 'hack'},
      {...files, 'js/extra.js': ''},
      {'manifest.json': files['manifest.json']!},
    ]) {
      await root.delete(recursive: true);
      await root.create();
      store = PluginTrustStore(
        reader: () => null,
        writer: (_) async {},
        publicKey: testTrustPublicKey,
      );
      downloads.clear();
      expect(await check(installed), PluginTrustMark.none);
      expect(await check(const {}), PluginTrustMark.none);
      expect(downloads, hasLength(1));
      expect(store.hasRecord('org.a'), isFalse);
    }
  });

  test('ארכיון שאינו זה שנחתם, או הורדה שנכשלה → אין סימון', () async {
    expect(
      await check(files, tokenSha: testSha('other')),
      PluginTrustMark.none,
    );
    expect(await check(files, status: 500), PluginTrustMark.none);
    // לא נקבע שהקבצים שונים, ולכן ניסיון נוסף מצליח.
    expect(await check(files), PluginTrustMark.verified);
  });

  test('שורת התקנה שאינה המניפסט שבקבצים → אין סימון ואין הורדה', () async {
    Map<String, dynamic> edited(Map<String, dynamic> changes) => {
      ...genuine.manifest.toJson(),
      ...changes,
    };
    for (final row in [
      for (final changes in [
        {'author': 'forged'},
        {
          'permissions': ['clipboard.read'],
        },
        {
          'network': {
            'enabled': true,
            'allowlist': ['https://evil.example'],
          },
        },
      ])
        genuine.copyWith(manifest: PluginManifest.fromJson(edited(changes))),
      genuine.copyWith(name: 'forged'),
      genuine.copyWith(entrypointPath: 'js/app.js'),
      genuine.copyWith(iconPath: 'other.png'),
    ]) {
      expect(await check(files, row: row), PluginTrustMark.none);
      expect(store.hasRecord('org.a'), isFalse);
    }
    expect(downloads, isEmpty);
    expect(await check(files), PluginTrustMark.verified);
  });

  test('השורה או התיקייה הוחלפו בזמן ההורדה → אין סימון', () async {
    expect(
      await check(
        files,
        onDownload: () =>
            File(
              p.join(root.path, 'manifest.json'),
            ).writeAsStringSync(
              jsonEncode({...genuine.manifest.toJson(), 'author': 'x'}),
            ),
      ),
      PluginTrustMark.none,
    );
    expect(
      await check(
        files,
        onDownload: () => root.deleteSync(recursive: true),
      ),
      PluginTrustMark.none,
    );
    // תיקייה שחסרה רגעית אינה נרשמת כשונה מהארכיון.
    expect(await check(files), PluginTrustMark.verified);
  });

  test('שחזור תקין אחרי התקנה ששונתה → נבדק מחדש ומסומן', () async {
    expect(
      await check({...files, 'js/app.js': 'hack'}),
      PluginTrustMark.none,
    );
    await store.forget('org.a');
    expect(await check(files), PluginTrustMark.verified);
  });

  test('קישור סימבולי בתיקיית ההתקנה → אין סימון', () async {
    final outside = await Directory.systemTemp.createTemp('prover_outside_');
    addTearDown(() => outside.delete(recursive: true));
    final target = File(p.join(outside.path, 'app.js'))
      ..writeAsStringSync('run()');
    await Directory(p.join(root.path, 'js')).create();
    await Link(p.join(root.path, 'js', 'app.js')).create(target.path);
    expect(
      await check({'manifest.json': files['manifest.json']!}),
      PluginTrustMark.none,
    );
  }, skip: Platform.isWindows ? 'יצירת קישור דורשת הרשאה' : false);

  test('מעבר למצב מנותק עוצר את שאר ההורדות', () async {
    final roots = {
      for (final id in ['org.a', 'org.b']) id: Directory(p.join(root.path, id)),
    };
    final plugins = <InstalledPlugin>[];
    for (final MapEntry(key: id, value: dir) in roots.entries) {
      final plugin = buildPlugin(pluginId: id).copyWith(installPath: dir.path);
      await dir.create();
      await File(
        p.join(dir.path, 'manifest.json'),
      ).writeAsString(jsonEncode(plugin.manifest.toJson()));
      plugins.add(plugin);
    }
    final cubit = PluginUpdatesCubit(
      service: PluginUpdateCheckService(
        client: MockClient(
          (_) async => http.Response(
            jsonEncode({
              'updates': [
                for (final id in roots.keys)
                  {
                    'uid': id,
                    'id': 'abc123',
                    'hasUpdate': false,
                    'trustToken': signTestTrustToken(
                      uid: id,
                      sha256: sha,
                      isVerified: true,
                      iat: 5,
                    ),
                  },
              ],
            }),
            200,
          ),
        ),
        updatesAllowedReader: () => networkAllowed,
      ),
      appVersionLoader: () async => '0.9.98',
      trustStore: store,
      readPlugin: (id) async => plugins.firstWhere((e) => e.pluginId == id),
      downloadServiceFactory: () => PluginDownloadService(
        client: MockClient((request) async {
          downloads.add(request.url);
          networkAllowed = false;
          return http.Response.bytes(archive, 200);
        }),
      ),
    );
    addTearDown(cubit.close);
    await cubit.ensureChecked(plugins);
    await cubit.pendingProofs;
    expect(downloads, hasLength(1));
  });
}
