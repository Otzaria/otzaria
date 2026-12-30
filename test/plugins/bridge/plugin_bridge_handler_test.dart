import 'dart:async';
import 'dart:convert';

import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/plugins/bridge/plugin_bridge_adapter.dart';
import 'package:otzaria/plugins/bridge/plugin_bridge_handler.dart';
import 'package:otzaria/plugins/models/installed_plugin.dart';
import 'package:otzaria/plugins/models/plugin_manifest.dart';
import 'package:otzaria/plugins/models/plugin_rpc_response.dart';
import 'package:otzaria/plugins/models/plugin_valid_permissions.dart';
import 'package:otzaria/plugins/repository/plugin_registry_repository.dart';
import 'package:otzaria/plugins/services/plugin_extended_validator.dart';

part 'plugin_bridge_handler_errors_cases.dart';
part 'plugin_bridge_handler_permissions_cases.dart';
part 'plugin_bridge_handler_rpc_cases.dart';

/// adapter פיקטיבי: מיישם רק את execute (השאר דרך noSuchMethod), סופר קריאות
/// ומחזיר ערך מוגדר מראש — כך אפשר לוודא אם execute נקרא בכלל ובאילו ארגומנטים.
class _FakeAdapter implements PluginBridgeAdapter {
  @override
  Future<T> withWindowDependencies<T>(
    Future<T> Function() action, {
    String? domain,
    String? rpcAction,
  }) => action();

  _FakeAdapter({this.result, this.errorToThrow});

  final dynamic result;

  /// אם מוגדר — execute יזרוק את החריגה הזו במקום להחזיר [result].
  final Object? errorToThrow;
  int executeCalls = 0;

  @override
  int get downloadPageGeneration => 0;

  String? lastDomain;
  String? lastAction;

  @override
  Object pageToken = Object();

  @override
  bool isCurrentPage(Object page) => identical(page, pageToken);

  @override
  Future<dynamic> execute(
    String domain,
    String action,
    Map<String, dynamic> args, {
    PluginRpcEventSink? eventSink,
  }) async {
    executeCalls++;
    lastDomain = domain;
    lastAction = action;
    if (errorToThrow != null) throw errorToThrow!;
    return result;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// controller ששומר את ה-handlers, כמו flutter_inappwebview.
class _HandlersController extends Fake implements InAppWebViewController {
  final handlers = <String, Function>{};

  @override
  void addJavaScriptHandler({
    required String handlerName,
    required Function callback,
  }) => handlers[handlerName] = callback;
}

/// registry שמחזיר ערך הרשאה קבוע ל-getPermission, בלי גישה ל-DB.
class _StubRegistry extends PluginRegistryRepository {
  _StubRegistry(this.grantValue);

  /// הערך שיוחזר מ-getPermission: true=הוענקה, false=נדחתה, null=לא הוגדרה.
  final bool? grantValue;

  @override
  Future<bool?> getPermission(String pluginId, String permission) async {
    return grantValue;
  }
}

/// registry שמעניק רק את ההרשאות שב-[granted].
class _GrantedRegistry extends PluginRegistryRepository {
  _GrantedRegistry(this.granted);

  final Set<String> granted;

  @override
  Future<bool?> getPermission(String pluginId, String permission) async =>
      granted.contains(permission);
}

class _PendingRegistry extends PluginRegistryRepository {
  final checked = Completer<void>();
  final grant = Completer<bool>();

  @override
  Future<bool?> getPermission(String pluginId, String permission) {
    checked.complete();
    return grant.future;
  }
}

/// RateLimiter שתמיד חוסם וסופר כמה פעמים נקרא — לבדיקת צימוד throttle/הרשאה
/// בלי תלות בתזמון (consume אמיתי מתחדש לפי שעון).
class _BlockingRateLimiter extends RateLimiter {
  int consumeCalls = 0;

  @override
  bool consume() {
    consumeCalls++;
    return false;
  }
}

class _CountingRateLimiter extends RateLimiter {
  int consumeCalls = 0;

  @override
  bool consume() {
    consumeCalls++;
    return true;
  }
}

InstalledPlugin _buildInstalledPlugin({List<String> permissions = const []}) {
  return InstalledPlugin(
    pluginId: 'test.plugin',
    name: 'Test Plugin',
    version: '1.0.0',
    installPath: '/',
    entrypointPath: 'index.html',
    enabled: true,
    pinned: true,
    manifest: PluginManifest(
      schemaVersion: 1,
      id: 'test.plugin',
      name: 'Test Plugin',
      version: '1.0.0',
      description: '',
      author: '',
      homepage: '',
      entrypoint: 'index.html',
      minAppVersion: '1.0.0',
      sdkVersion: '1.x',
      permissions: permissions,
      networkEnabled: false,
      networkAllowlist: const [],
      toolTabTitle: 'Test Plugin',
      toolTabOrder: 1,
      defaultPinned: true,
      publishedDataTypes: const [],
    ),
    installedAt: DateTime(2026),
    updatedAt: DateTime(2026),
  );
}

/// בקשת RPC ל-getBookContent (הקריאה היחידה המוחרגת ממגביל הקצב).
List<dynamic> _getBookContentRequest() => [
  {
    'method': 'library.getBookContent',
    'payload': {'bookId': 'ספר-כלשהו'},
  },
];

/// בקשת RPC ל-shortcut.create.
List<dynamic> _shortcutCreateRequest() => [
  {
    'method': 'shortcut.create',
    'payload': {'label': 'בדיקה'},
  },
];

/// בקשת RPC ל-plugin.openOther.
List<dynamic> _openOtherRequest() => [
  {
    'method': 'plugin.openOther',
    'payload': {'pluginId': 'other.plugin'},
  },
];

/// בקשת RPC ל-feedback.report.
List<dynamic> _feedbackReportRequest() => [
  {
    'method': 'feedback.report',
    'payload': {'details': 'התוסף קורס'},
  },
];

/// בקשת RPC ל-feedback.sendEmail.
List<dynamic> _feedbackSendEmailRequest() => [
  {
    'method': 'feedback.sendEmail',
    'payload': {'to': 'a@b.c', 'subject': 'x', 'body': 'y'},
  },
];

/// בקשת RPC ל-app.openUrl.
List<dynamic> _openUrlRequest() => [
  {
    'method': 'app.openUrl',
    'payload': {'url': 'https://example.com'},
  },
];

/// בקשת RPC ל-app.getConnectivity.
List<dynamic> _getConnectivityRequest() => [
  {'method': 'app.getConnectivity', 'payload': <String, dynamic>{}},
];

List<dynamic> _cancelSearchRequest({bool includeExtraKey = false}) => [
  {
    'method': 'search.query',
    'payload': {
      '__cancelStreamId': 'search_test_1',
      if (includeExtraKey) 'query': 'בדיקה',
    },
  },
];

List<dynamic> _cancelNetworkFetchRequest({bool includeExtraKey = false}) => [
  {
    'method': 'network.fetchStream',
    'payload': {
      '__cancelStreamId': 'network_test_1',
      if (includeExtraKey) 'url': 'https://example.com',
    },
  },
];

void main() {
  _rpcTests();

  _permissionTests();

  _errorAndDecisionTests();
}
