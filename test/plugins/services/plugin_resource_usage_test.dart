import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/plugins/models/installed_plugin.dart';
import 'package:otzaria/plugins/models/plugin_manifest.dart';
import 'package:otzaria/plugins/services/plugin_asset_scheme.dart';
import 'package:otzaria/plugins/services/plugin_resource_usage.dart';
import 'package:path/path.dart' as p;

class _Environment extends Fake implements WebViewEnvironment {
  _Environment(this.read);

  final Future<List<BrowserProcessInfo>> Function() read;
  var calls = 0;

  @override
  Future<List<BrowserProcessInfo>> getProcessInfos() {
    calls++;
    return read();
  }
}

InstalledPlugin _plugin(
  String id, {
  PluginWindowsStorageOrigin? origin = PluginWindowsStorageOrigin.isolated,
  String? installPath,
  String sourceType = 'packaged',
  String entrypoint = 'index.html',
}) => InstalledPlugin(
  pluginId: id,
  name: id,
  version: '1.0.0',
  installPath: installPath ?? '/plugins/$id',
  entrypointPath: entrypoint,
  enabled: true,
  pinned: false,
  sourceType: sourceType,
  windowsStorageOrigin: origin,
  manifest: PluginManifest.fromJson({
    'schemaVersion': 1,
    'id': id,
    'name': id,
    'version': '1.0.0',
    'entrypoint': 'index.html',
    'permissions': const <String>[],
  }),
  installedAt: DateTime(2026),
  updatedAt: DateTime(2026),
);

BrowserProcessInfo _renderer(int? pid, List<String>? urls) =>
    BrowserProcessInfo(
      kind: BrowserProcessKind.RENDERER,
      processId: pid,
      frameInfos: urls
          ?.map(
            (url) => FrameInfo(
              isMainFrame: true,
              request: URLRequest(url: WebUri(url)),
            ),
          )
          .toList(),
    );

String _page(String id) =>
    '${pluginAssetOrigin(id, isolated: true)}/index.html';

ProcessUsage _usage(int n) =>
    (privateBytes: n, workingSetBytes: n * 2, cpuTimeMs: n * 3);

PluginResourceUsage _service(
  WebViewEnvironment? environment, {
  Map<int, ProcessUsage> usage = const {},
  List<List<int>>? requested,
  Duration timeout = const Duration(seconds: 5),
}) => PluginResourceUsage(
  environment: () => environment,
  timeout: timeout,
  readUsage: (pids) async {
    requested?.add(pids);
    return (sampledAtMs: 1000, processes: [for (final id in pids) usage[id]]);
  },
);

void main() {
  setUp(() => debugDefaultTargetPlatformOverride = TargetPlatform.windows);
  tearDown(() => debugDefaultTargetPlatformOverride = null);

  Matcher unavailable() => throwsA(
    isA<Exception>().having(
      (e) => e.toString(),
      'message',
      contains('error.unavailable'),
    ),
  );

  group('pluginIdsOfProcess', () {
    test('כל תוסף מזוהה לפי ה-origin שלו', () {
      final plugins = [_plugin('org.a'), _plugin('org.b')];
      expect(pluginIdsOfProcess(_renderer(1, [_page('org.b')]), plugins), {
        'org.b',
      });
    });

    test('דף file מזוהה לפי תיקיית התוסף, גם עם fragment ו-query', () {
      final root = p.join(Directory.systemTemp.path, 'installed', 'תוסף');
      final plugins = [
        _plugin(
          'org.legacy',
          origin: PluginWindowsStorageOrigin.legacyFile,
          installPath: root,
        ),
        _plugin(
          'org.other',
          origin: PluginWindowsStorageOrigin.legacyFile,
          installPath: '$root-2',
        ),
      ];
      final url = '${Uri.file(p.join(root, 'index.html'))}?a=1#/page';
      expect(pluginIdsOfProcess(_renderer(1, [url]), plugins), {'org.legacy'});
    });

    test('תוסף משרת פיתוח מזוהה לפי הכתובת והפורט', () {
      final plugins = [
        _plugin(
          'org.dev',
          sourceType: 'localhost_dev',
          entrypoint: 'http://localhost:5173/index.html',
        ),
      ];
      expect(
        pluginIdsOfProcess(_renderer(1, ['http://localhost:5173/x']), plugins),
        {'org.dev'},
      );
      expect(
        pluginIdsOfProcess(_renderer(1, ['http://localhost:9000/x']), plugins),
        isEmpty,
      );
    });

    test('אתר חיצוני אינו משויך לאף תוסף', () {
      expect(
        pluginIdsOfProcess(_renderer(1, ['https://example.com/']), [
          _plugin('org.a'),
        ]),
        isEmpty,
      );
    });
  });

  group('PluginResourceUsage.read', () {
    test('מסכם את התהליכים של כל תוסף ומודד רק אותם', () async {
      final requested = <List<int>>[];
      final environment = _Environment(
        () async => [
          BrowserProcessInfo(kind: BrowserProcessKind.GPU, processId: 9),
          _renderer(1, [_page('org.a')]),
          _renderer(2, [_page('org.a')]),
          _renderer(3, [_page('org.b')]),
          _renderer(4, ['https://example.com/private']),
        ],
      );
      final result =
          await _service(
            environment,
            usage: {1: _usage(10), 2: _usage(5), 3: _usage(7)},
            requested: requested,
          ).read(
            plugins: [_plugin('org.a'), _plugin('org.b'), _plugin('org.idle')],
            runningPluginIds: {'org.a', 'org.b'},
          );

      expect(requested, [
        [1, 2, 3],
      ]);
      expect(result, {
        'supported': true,
        'sampledAt': 1000,
        'processorCount': Platform.numberOfProcessors,
        'plugins': [
          {
            'pluginId': 'org.a',
            'processCount': 2,
            'privateBytes': 15,
            'workingSetBytes': 30,
            'cpuTimeMs': 45,
          },
          {
            'pluginId': 'org.b',
            'processCount': 1,
            'privateBytes': 7,
            'workingSetBytes': 14,
            'cpuTimeMs': 21,
          },
        ],
      });
    });

    test('תוסף שפועל בלי תהליך מדיד מוחזר עם null ולא עם 0', () async {
      final result =
          await _service(
            _Environment(
              () async => [
                _renderer(1, [_page('org.a')]),
                _renderer(null, [_page('org.b')]),
              ],
            ),
          ).read(
            plugins: [_plugin('org.a'), _plugin('org.b')],
            runningPluginIds: {'org.a', 'org.b'},
          );

      for (final entry in result['plugins']! as List) {
        expect(entry, containsPair('processCount', 0));
        expect(entry, containsPair('privateBytes', null));
        expect(entry, containsPair('workingSetBytes', null));
        expect(entry, containsPair('cpuTimeMs', null));
      }
      expect(result['plugins'], hasLength(2));
    });

    test('בלי סביבה, בלי ממשק מתאים או בלי מידע על דפים — אין תמיכה', () async {
      final environments = [
        null,
        _Environment(
          () async => throw PlatformException(code: 'process_info_unsupported'),
        ),
        _Environment(() async => [_renderer(1, null)]),
      ];
      for (final environment in environments) {
        final result = await _service(environment).read(
          plugins: [_plugin('org.a')],
          runningPluginIds: {'org.a'},
        );
        expect(result['supported'], isFalse);
        expect(result['plugins'], isEmpty);
      }
    });

    test('קריאות סמוכות חולקות דגימה אחת', () async {
      final environment = _Environment(
        () async => [
          _renderer(1, [_page('org.a')]),
        ],
      );
      final service = _service(environment, usage: {1: _usage(1)});
      Future<Object?> read() => service.read(
        plugins: [_plugin('org.a')],
        runningPluginIds: {'org.a'},
      );

      await Future.wait([read(), read()]);
      await read();
      expect(environment.calls, 1);
    });

    test('כשל אינו נשמר: הקריאה הבאה מודדת מחדש', () async {
      var fail = true;
      final environment = _Environment(() async {
        if (fail) {
          throw PlatformException(code: 'process_info_collection_failed');
        }
        return [
          _renderer(1, [_page('org.a')]),
        ];
      });
      final service = _service(environment, usage: {1: _usage(1)});
      Future<Map<String, Object?>> read() => service.read(
        plugins: [_plugin('org.a')],
        runningPluginIds: {'org.a'},
      );

      await expectLater(read(), unavailable());
      fail = false;
      expect((await read())['supported'], isTrue);
    });

    test('מנייה שאינה חוזרת מסתיימת ב-error.unavailable', () async {
      final never = Completer<List<BrowserProcessInfo>>();
      await expectLater(
        _service(
          _Environment(() => never.future),
          timeout: const Duration(milliseconds: 10),
        ).read(plugins: [_plugin('org.a')], runningPluginIds: {'org.a'}),
        unavailable(),
      );
    });

    test(
      'הקריאה ממערכת ההפעלה מודדת תהליך אמיתי ומדלגת על תהליך חסר',
      () async {
        final environment = _Environment(
          () async => [
            _renderer(pid, [_page('org.a')]),
            // מזהי תהליכים ב-Windows הם כפולות של 4.
            _renderer(3, [_page('org.b')]),
          ],
        );
        final service = PluginResourceUsage(environment: () => environment);
        final result = await service.read(
          plugins: [_plugin('org.a'), _plugin('org.b')],
          runningPluginIds: const {},
        );

        final [own, missing] = (result['plugins']! as List)
            .cast<Map<String, Object?>>();
        expect(own['processCount'], 1);
        expect(own['privateBytes'], greaterThan(1 << 20));
        expect(own['workingSetBytes'], greaterThan(1 << 20));
        expect(own['cpuTimeMs'], inInclusiveRange(1, 3600 * 1000));
        expect(missing['processCount'], 0);
      },
      skip: Platform.isWindows ? false : 'Windows בלבד',
    );
  });
}
