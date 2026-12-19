import 'package:flutter/material.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/plugins/models/installed_plugin.dart';
import 'package:otzaria/plugins/models/plugin_manifest.dart';
import 'package:otzaria/plugins/repository/plugin_registry_repository.dart';
import 'package:otzaria/plugins/view/plugin_webview_host.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';

import '../../helpers/memory_settings_cache.dart';

/// כל ההרשאות מוענקות: מה שמכריע הוא המניפסט.
class _GrantAllRegistry extends Fake implements PluginRegistryRepository {
  @override
  Future<bool?> getPermission(String pluginId, String permission) async => true;
}

class _HostWidget extends StatefulWidget {
  const _HostWidget({this.allowlist = const []});

  final List<String> allowlist;

  @override
  State<_HostWidget> createState() => _Host();
}

class _Host extends State<_HostWidget> with PluginWebViewHost {
  @override
  late final plugin = InstalledPlugin(
    pluginId: 'test.plugin',
    name: 'Test',
    version: '1.0.0',
    installPath: '/',
    entrypointPath: '/index.html',
    enabled: true,
    pinned: false,
    manifest: PluginManifest(
      schemaVersion: 1,
      id: 'test.plugin',
      name: 'Test',
      version: '1.0.0',
      description: '',
      author: '',
      homepage: '',
      entrypoint: 'index.html',
      minAppVersion: '0.9.98',
      sdkVersion: '1.x',
      permissions: const [],
      networkEnabled: widget.allowlist.isNotEmpty,
      networkAllowlist: widget.allowlist,
      toolTabTitle: 'Test',
      toolTabOrder: 1,
      defaultPinned: false,
      publishedDataTypes: const [],
    ),
    installedAt: DateTime(2026),
    updatedAt: DateTime(2026),
  );

  @override
  String get instanceId => 'test';

  @override
  String get logTag => 'Plugin';

  @override
  BuildContext? get dialogContext => null;

  @override
  Widget build(BuildContext context) => const SizedBox();
}

final _github = WebUri('https://github.com/Otzaria/otzaria');
const _local = 'http://127.0.0.1:11434';

Future<_Host> _pumpHost(
  WidgetTester tester, {
  List<String> allowlist = const [],
}) async {
  await tester.pumpWidget(_HostWidget(allowlist: allowlist));
  return tester.state<_Host>(find.byType(_HostWidget))
    ..pluginRegistryRepository = _GrantAllRegistry();
}

NavigationAction _navigation(WebUri url, {required bool mainFrame}) =>
    NavigationAction(
      request: URLRequest(url: url),
      isForMainFrame: mainFrame,
    );

/// כותרות Accept כפי שנמדדו ב-Chromium בשלב היירוט (19.12): ניווט של הדף או
/// של iframe, ו-fetch/XHR/סקריפט/תמונה/גיליון סגנון.
const _documentAccept =
    'text/html,application/xhtml+xml,application/xml;q=0.9,image/avif,'
    'image/webp,image/apng,*/*;q=0.8,application/signed-exchange;v=b3;q=0.7';
const _subresourceAccepts = {
  'fetch': '*/*',
  'image': 'image/avif,image/webp,image/apng,image/svg+xml,image/*,*/*;q=0.8',
  'stylesheet': 'text/css,*/*;q=0.1',
};

/// בקשה בצורה של Windows: ה-fork מסמן כל בקשה `isForMainFrame: true`.
WebResourceRequest _windowsRequest(WebUri url, String accept) =>
    WebResourceRequest(
      url: url,
      isForMainFrame: true,
      headers: {'Accept': accept, 'Upgrade-Insecure-Requests': '1'},
    );

Future<(WebResourceResponse?, List<Uri>)> _intercept(
  WidgetTester tester,
  WebResourceRequest request, {
  List<String> allowlist = const [],
}) async {
  final host = await _pumpHost(tester, allowlist: allowlist);
  final blocked = <Uri>[];
  final response = await tester.runAsync(
    () => host.interceptPluginRequest(request, onBlockedWebsite: blocked.add),
  );
  return (response, blocked);
}

void main() {
  setUpAll(() => Settings.init(cacheProvider: MemorySettingsCache()));

  group('בקשה לאתר שהתוסף לא רשאי לפתוח', () {
    testWidgets('ניווט של מסמך: 204 בלי גוף, והלשונית מקבלת את הכתובת', (
      tester,
    ) async {
      final (response, blocked) = await _intercept(
        tester,
        _windowsRequest(_github, _documentAccept),
      );
      // 204: הדפדפן מבטל את הניווט, והדף של התוסף וההיסטוריה נשארים. אין דף
      // ביניים, ולכן אין "חזרה" שתלוי בהיסטוריה או בטיימר.
      expect(response?.statusCode, 204);
      expect(response?.data, isNull);
      expect(blocked, [_github]);
    });

    testWidgets('כותרת accept באותיות קטנות (Android) מזוהה גם היא', (
      tester,
    ) async {
      final (response, blocked) = await _intercept(
        tester,
        WebResourceRequest(
          url: _github,
          isForMainFrame: true,
          headers: {'accept': _documentAccept},
        ),
      );
      expect(response?.statusCode, 204);
      expect(blocked, [_github]);
    });

    for (final MapEntry(key: kind, value: accept)
        in _subresourceAccepts.entries) {
      testWidgets('Windows, $kind (isForMainFrame: true): 403 ריק כמו קודם', (
        tester,
      ) async {
        final (response, blocked) = await _intercept(
          tester,
          _windowsRequest(_github, accept),
        );
        expect(response?.statusCode, 403);
        expect(response?.data, isNull);
        expect(blocked, isEmpty);
      });
    }

    testWidgets('בקשה בלי כותרות: 403 ריק, בלי הודעה', (tester) async {
      final (response, blocked) = await _intercept(
        tester,
        WebResourceRequest(url: _github, isForMainFrame: true),
      );
      expect(response?.statusCode, 403);
      expect(response?.data, isNull);
      expect(blocked, isEmpty);
    });

    testWidgets('בקשת משנה מסומנת (isForMainFrame: false): 403 ריק', (
      tester,
    ) async {
      final (response, blocked) = await _intercept(
        tester,
        WebResourceRequest(
          url: _github,
          isForMainFrame: false,
          headers: {'Accept': _documentAccept},
        ),
      );
      expect(response?.statusCode, 403);
      expect(response?.data, isNull);
      expect(blocked, isEmpty);
    });

    testWidgets('אתר שהתוסף רשאי לפתוח: הבקשה עוברת, בלי הודעה', (
      tester,
    ) async {
      final (response, blocked) = await _intercept(
        tester,
        _windowsRequest(WebUri('$_local/api'), _documentAccept),
        allowlist: const [_local],
      );
      expect(response, isNull);
      expect(blocked, isEmpty);
    });
  });

  group('ניווט לאתר שהתוסף לא רשאי לפתוח', () {
    for (final mainFrame in [true, false]) {
      testWidgets('CANCEL; הודעה רק במסגרת הראשית ($mainFrame)', (
        tester,
      ) async {
        final host = await _pumpHost(tester);
        final blocked = <Uri>[];
        final policy = await tester.runAsync(
          () => host.pluginNavigationPolicy(
            _navigation(_github, mainFrame: mainFrame),
            onBlockedWebsite: blocked.add,
          ),
        );
        expect(policy, NavigationActionPolicy.CANCEL);
        expect(blocked, mainFrame ? [_github] : isEmpty);
      });
    }

    testWidgets('אתר שהתוסף רשאי לפתוח: ALLOW, בלי הודעה', (tester) async {
      final host = await _pumpHost(tester, allowlist: const [_local]);
      final blocked = <Uri>[];
      final policy = await tester.runAsync(
        () => host.pluginNavigationPolicy(
          _navigation(WebUri('$_local/api'), mainFrame: true),
          onBlockedWebsite: blocked.add,
        ),
      );
      expect(policy, NavigationActionPolicy.ALLOW);
      expect(blocked, isEmpty);
    });
  });
}
