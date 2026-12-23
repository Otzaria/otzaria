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

/// כך מגיעה בקשה מה-fork של Windows אחרי 6965h: `isForMainFrame: true` רק לבקשת
/// המסמך העליון של ניווט המסגרת הראשית (NavigationStarting), ו-false ל-iframe,
/// ל-fetch/XHR ולמשאבי משנה — גם כשהם מבקשים HTML.
const _htmlAccept =
    'text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8';

WebResourceRequest _request(WebUri url, {required bool? mainFrame}) =>
    WebResourceRequest(
      url: url,
      isForMainFrame: mainFrame,
      headers: {'Accept': _htmlAccept},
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
    testWidgets('המסמך העליון של המסגרת הראשית: 204 בלי גוף, והלשונית מקבלת '
        'את הכתובת', (tester) async {
      final (response, blocked) = await _intercept(
        tester,
        _request(_github, mainFrame: true),
      );
      // 204: הדפדפן מבטל את הניווט, והדף של התוסף וההיסטוריה נשארים.
      expect(response?.statusCode, 204);
      expect(response?.data, isNull);
      expect(blocked, [_github]);
    });

    // iframe, fetch/XHR של HTML כנתונים, תמונה, גיליון סגנון: ה-fork מסמן
    // אותם false. אין זיהוי לפי Accept: גם Accept של מסמך מקבל 403.
    for (final mainFrame in [false, null]) {
      testWidgets('isForMainFrame: $mainFrame (iframe/fetch): 403 ריק, '
          'בלי הודעה', (tester) async {
        final (response, blocked) = await _intercept(
          tester,
          _request(_github, mainFrame: mainFrame),
        );
        expect(response?.statusCode, 403);
        expect(response?.data, isNull);
        expect(blocked, isEmpty);
      });
    }

    testWidgets('אתר שהתוסף רשאי לפתוח: הבקשה עוברת, בלי הודעה', (
      tester,
    ) async {
      final (response, blocked) = await _intercept(
        tester,
        _request(WebUri('$_local/api'), mainFrame: true),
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
