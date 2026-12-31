import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:otzaria/plugins/bloc/plugin_updates_cubit.dart';
import 'package:otzaria/plugins/models/plugin_store_trust.dart';
import 'package:otzaria/plugins/services/plugin_download_service.dart';
import 'package:otzaria/plugins/services/plugin_trust_store.dart';
import 'package:otzaria/plugins/services/plugin_update_check_service.dart';
import 'package:path/path.dart' as p;

import 'plugin_trust_token_test_support.dart';
import 'plugin_update_check_service_test.dart' show buildPlugin;

void main() {
  const files = {'manifest.json': '{}', 'js/app.js': 'run()'};
  late Directory root;
  late List<int> archive;
  late String sha;
  late PluginTrustStore store;
  late List<Uri> downloads;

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
  });

  /// מריץ בדיקת חנות על התקנה שקבציה [installed] ואין לה ארכיון רשום.
  Future<PluginTrustMark> check(
    Map<String, String> installed, {
    String? tokenSha,
    int status = 200,
  }) async {
    for (final MapEntry(key: name, value: text) in installed.entries) {
      final file = File(p.join(root.path, name));
      await file.create(recursive: true);
      await file.writeAsString(text);
    }
    final plugin = buildPlugin(
      pluginId: 'org.a',
    ).copyWith(installPath: root.path);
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
        updatesAllowedReader: () => true,
      ),
      appVersionLoader: () async => '0.9.98',
      trustStore: store,
      downloadServiceFactory: () => PluginDownloadService(
        client: MockClient((request) async {
          downloads.add(request.url);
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
      {'manifest.json': '{}'},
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
}
