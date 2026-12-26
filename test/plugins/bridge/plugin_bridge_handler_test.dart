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
  group('reader fixed page RPC', () {
    test('כל המתודות דורשות reader.fixed_page מוצהרת ומוענקת', () async {
      for (final method in const [
        'reader.getFixedPageInfo',
        'reader.getFixedPagePages',
        'reader.goToFixedPage',
        'reader.setFixedPageView',
        'reader.getFixedPageLayout',
      ]) {
        for (final (permissions, grant) in [
          (const ['reader.open'], true),
          (const ['reader.fixed_page'], false),
          (const ['reader.fixed_page'], true),
        ]) {
          final adapter = _FakeAdapter(result: true);
          final handler = PluginBridgeHandler(
            _buildInstalledPlugin(permissions: permissions),
            adapter: adapter,
            registry: _StubRegistry(grant),
          );
          final response = await handler.handleRpcForTesting([
            {'method': method, 'payload': <String, dynamic>{}},
          ]) as Map;
          final allowed = grant && permissions.contains('reader.fixed_page');
          expect(response['success'], allowed, reason: '$method $permissions');
          if (!allowed) {
            expect(response['error']['code'], 'permission_denied');
          }
          expect(adapter.executeCalls, allowed ? 1 : 0);
        }
      }
    });
  });

  group('semantic RPC', () {
    final request = [
      {'method': 'semantic.getStatus', 'payload': <String, dynamic>{}},
    ];

    test('גישה דורשת הצהרה והענקה של ההרשאה הייעודית', () async {
      for (final (permissions, grant) in [
        (const ['search.fulltext.read'], true),
        (const ['search.semantic.read'], false),
        (const ['search.semantic.read'], true),
      ]) {
        final adapter = _FakeAdapter(result: 'ready');
        final handler = PluginBridgeHandler(
          _buildInstalledPlugin(permissions: permissions),
          adapter: adapter,
          registry: _StubRegistry(grant),
        );
        final response = await handler.handleRpcForTesting(request) as Map;
        final allowed = grant && permissions.contains('search.semantic.read');
        expect(response['success'], allowed);
        expect(adapter.executeCalls, allowed ? 1 : 0);
      }
    });

    test('embed דורש הרשאה ייעודית ומחייב יחידת קצב אחת לכל אצווה', () async {
      for (final count in [1, 64]) {
        for (final (permissions, grant) in [
          (const ['search.fulltext.read'], true),
          (const ['search.semantic.read'], false),
          (const ['search.semantic.read'], true),
        ]) {
          final limiter = _CountingRateLimiter();
          final adapter = _FakeAdapter(
            result: {'vectors': List.filled(count, 'AAAAAA==')},
          );
          final handler = PluginBridgeHandler(
            _buildInstalledPlugin(permissions: permissions),
            adapter: adapter,
            registry: _StubRegistry(grant),
            rateLimiter: limiter,
          );
          final response = await handler.handleRpcForTesting([
            {
              'method': 'semantic.embed',
              'payload': {'texts': List.filled(count, 'אמר רבא')},
            },
          ]) as Map;
          final allowed = grant && permissions.contains('search.semantic.read');
          expect(response['success'], allowed);
          expect(adapter.executeCalls, allowed ? 1 : 0);
          expect(limiter.consumeCalls, 1);
          if (allowed) {
            expect(adapter.lastDomain, 'semantic');
            expect(adapter.lastAction, 'embed');
          }
        }
      }
      expect(PluginBridgeHandler.hasOwnTimeout('semantic.embed'), isTrue);
      expect(PluginBridgeHandler.isRateLimitExempt('semantic.embed'), isFalse);
    });

    test('embed אינו עוקף מגביל קצב מרוקן', () async {
      final limiter = _BlockingRateLimiter();
      final adapter = _FakeAdapter();
      final handler = PluginBridgeHandler(
        _buildInstalledPlugin(permissions: const ['search.semantic.read']),
        adapter: adapter,
        registry: _StubRegistry(true),
        rateLimiter: limiter,
      );
      final response = await handler.handleRpcForTesting([
        {
          'method': 'semantic.embed',
          'payload': {
            'texts': ['אמר רבא'],
          },
        },
      ]) as Map;
      expect(response['error']['code'], 'error.rate_limited');
      expect(adapter.executeCalls, 0);
      expect(limiter.consumeCalls, 1);
    });

    test('embed בדף שהוחלף בזמן הרשאה אינו מתחיל עבודה', () async {
      final adapter = _FakeAdapter();
      final registry = _PendingRegistry();
      final handler = PluginBridgeHandler(
        _buildInstalledPlugin(permissions: const ['search.semantic.read']),
        adapter: adapter,
        registry: registry,
      );
      final response = handler.handleRpcForTesting([
        {
          'method': 'semantic.embed',
          'payload': {
            'texts': ['אמר רבא'],
          },
        },
      ]);
      await registry.checked.future;
      adapter.pageToken = Object();
      registry.grant.complete(true);
      expect((await response as Map)['error']['code'], 'error.unavailable');
      expect(adapter.executeCalls, 0);
    });

    test('דף שהוחלף בזמן בדיקת ההרשאה לא מתחיל עבודה', () async {
      final adapter = _FakeAdapter();
      final registry = _PendingRegistry();
      final handler = PluginBridgeHandler(
        _buildInstalledPlugin(permissions: const ['search.semantic.read']),
        adapter: adapter,
        registry: registry,
      );
      final response = handler.handleRpcForTesting(request);
      await registry.checked.future;
      adapter.pageToken = Object();
      registry.grant.complete(true);
      expect((await response as Map)['error']['code'], 'error.unavailable');
      expect(adapter.executeCalls, 0);
    });
  });

  group('PluginBridgeHandler.isRateLimitExempt', () {
    test('library.getBookContent מוחרג ממגביל הקצב', () {
      // טעינת ספר מלא מחולקת ל-chunks ומחייבת עשרות קריאות רצופות; ספירתן
      // במגביל הקצב חתכה את הטעינה באמצע (חצי ספר).
      expect(
        PluginBridgeHandler.isRateLimitExempt('library.getBookContent'),
        isTrue,
      );
    });

    test('קריאות אחרות אינן מוחרגות וממשיכות להיות מוגבלות', () {
      expect(
        PluginBridgeHandler.isRateLimitExempt('library.getBookToc'),
        isFalse,
      );
      expect(PluginBridgeHandler.isRateLimitExempt('library.getTree'), isFalse);
      expect(PluginBridgeHandler.isRateLimitExempt('storage.set'), isFalse);
      expect(
        PluginBridgeHandler.isRateLimitExempt('reader.setHighlight'),
        isFalse,
      );
      expect(PluginBridgeHandler.isRateLimitExempt(''), isFalse);
    });
  });

  // #3380: הערך השמור עובר בלי פענוח, והתוסף מקבל בדיוק את מה שקיבל קודם.
  test('JSON שמור נשלח כמות שהוא, זהה לתשובה המפוענחת', () async {
    final shapes = <Object?>[
      {
        'items': [
          for (var i = 0; i < 50; i++)
            {
              'id': i,
              'text': 'שורה "$i"\n\t\\',
              'tags': ['a', 'ב'],
            },
        ],
      },
      [1, -0.5, 1.0, 1e21, 9007199254740993, true, false, null],
      'מחרוזת עם "גרשיים" ו-\u2028 ו-\u0000 ו-\n ו-😀',
      42,
      3.25,
      true,
      null,
      <String, Object?>{},
      <Object?>[],
      {
        'deep': {
          'a': [
            {
              'b': [
                {'c': 'ד'},
              ],
            },
          ],
        },
      },
    ];
    for (final shape in shapes) {
      final raw = jsonEncode(shape);
      final handler = PluginBridgeHandler(
        _buildInstalledPlugin(permissions: const ['plugin.storage.read']),
        adapter: _FakeAdapter(result: JavaScriptHandlerJsonResult(raw)),
        registry: _StubRegistry(true),
      );

      final response = await handler.handleRpcForTesting([
        {
          'method': 'storage.get',
          'payload': const {'key': 'k'},
        },
      ]);

      expect(response, isA<JavaScriptHandlerJsonResult>(), reason: raw);
      expect(
        JavaScriptHandlerJsonResult.encode(response),
        jsonEncode(PluginRpcResponse.success(jsonDecode(raw)).toJson()),
        reason: raw,
      );
    }
  });

  group('network.fetch הוסר', () {
    test('הקריאה נדחית ב-error.unknown_method ואינה מגיעה לאדפטר', () async {
      final adapter = _FakeAdapter();
      final handler = PluginBridgeHandler(
        _buildInstalledPlugin(permissions: const ['network.access']),
        adapter: adapter,
        registry: _StubRegistry(true),
      );

      final response = await handler.handleRpcForTesting([
        {
          'method': 'network.fetch',
          'payload': const {'url': 'https://example.com'},
        },
      ]) as Map;

      expect(response['success'], isFalse);
      expect(response['error']['code'], 'error.unknown_method');
      expect(adapter.executeCalls, 0);
    });

    test('אינה מוכרת לוולידטור ואינה בטבלת ההרשאות', () {
      expect(
        PluginExtendedValidator.knownApiMethods,
        isNot(contains('network.fetch')),
      );
      expect(
        PluginBridgeHandler.methodPermissions.containsKey('network.fetch'),
        isFalse,
      );
      expect(PluginBridgeHandler.hasOwnTimeout('network.fetch'), isFalse);
    });
  });

  group('PluginBridgeHandler.hasOwnTimeout', () {
    test('פעולות עם timeout פנימי מוחרגות מ-timeout ברירת המחדל', () {
      // פעולות I/O ארוכות שנחתכו על קבצים גדולים ע"י ה-30 שניות.
      expect(PluginBridgeHandler.hasOwnTimeout('search.query'), isTrue);
      expect(PluginBridgeHandler.hasOwnTimeout('network.fetchStream'), isTrue);
      expect(PluginBridgeHandler.hasOwnTimeout('network.download'), isTrue);
      expect(PluginBridgeHandler.hasOwnTimeout('network.fetchFile'), isTrue);
      expect(PluginBridgeHandler.hasOwnTimeout('fs.extractZip'), isTrue);
      // ממתין לדיאלוג אישור — timeout גנרי היה מדווח כשל אחרי שליחה בפועל.
      expect(PluginBridgeHandler.hasOwnTimeout('feedback.report'), isTrue);
      // דיאלוג ההדפסה של המערכת ממתין לבחירת מדפסת ללא הגבלת זמן.
      expect(PluginBridgeHandler.hasOwnTimeout('ui.print'), isTrue);
      expect(PluginBridgeHandler.hasOwnTimeout('ui.printFile'), isTrue);
      expect(PluginBridgeHandler.hasOwnTimeout('ui.exportPdf'), isTrue);
    });

    test('שאר הקריאות נשארות תחת timeout ברירת המחדל', () {
      expect(PluginBridgeHandler.hasOwnTimeout('fs.deleteFile'), isFalse);
      expect(
        PluginBridgeHandler.hasOwnTimeout('library.getBookContent'),
        isFalse,
      );
      expect(PluginBridgeHandler.hasOwnTimeout(''), isFalse);
    });
  });

  group('RateLimiter', () {
    test('מתחיל עם 50 טוקנים וחוסם לאחר שהם נגמרים בפרץ אחד', () {
      final limiter = RateLimiter();
      var allowed = 0;
      // פרץ מיידי של 60 קריאות: 50 הראשונות אמורות לעבור, השאר להיחסם
      // (הטוקנים מתחדשים רק ~1 כל 10ms, וכאן אין שהייה ביניהן).
      for (var i = 0; i < 60; i++) {
        if (limiter.consume()) allowed++;
      }
      expect(allowed, lessThanOrEqualTo(51));
      expect(allowed, greaterThanOrEqualTo(50));
    });
  });

  // אכיפת ההרשאות ב-_handleRpc עצמו — לא רק שה-helper הסטטי מחזיר true.
  // getBookContent דורש את ההרשאה 'library.content.read', וההחרגה ממגביל הקצב
  // מותנית בכך שההרשאה *הוענקה בפועל* (ראה ההערה ב-plugin_bridge_handler.dart).
  group('PluginBridgeHandler._handleRpc — אכיפת הרשאות', () {
    const contentPermission = 'library.content.read';

    PluginBridgeHandler buildHandler({
      required List<String> declaredPermissions,
      required bool? granted,
      required _FakeAdapter adapter,
      RateLimiter? rateLimiter,
    }) {
      return PluginBridgeHandler(
        _buildInstalledPlugin(permissions: declaredPermissions),
        adapter: adapter,
        registry: _StubRegistry(granted),
        rateLimiter: rateLimiter,
      );
    }

    test(
      'הרשאה הוצהרה אך לא הוענקה → permission_denied, adapter.execute לא נקרא',
      () async {
        final adapter = _FakeAdapter();
        final handler = buildHandler(
          declaredPermissions: const [contentPermission],
          granted: false,
          adapter: adapter,
        );

        final resp = await handler.handleRpcForTesting(
          _getBookContentRequest(),
        ) as Map<String, dynamic>;

        expect(resp['success'], isFalse);
        expect(resp['error']['code'], 'permission_denied');
        expect(adapter.executeCalls, 0);
      },
    );

    test(
      'הרשאה לא הוצהרה כלל במניפסט → permission_denied, execute לא נקרא',
      () async {
        final adapter = _FakeAdapter();
        final handler = buildHandler(
          declaredPermissions: const [], // המניפסט ריק
          granted: true, // גם אם ה-DB היה מאשר — ההצהרה חסרה
          adapter: adapter,
        );

        final resp = await handler.handleRpcForTesting(
          _getBookContentRequest(),
        ) as Map<String, dynamic>;

        expect(resp['success'], isFalse);
        expect(resp['error']['code'], 'permission_denied');
        expect(adapter.executeCalls, 0);
      },
    );

    test('shortcut.create ללא ui.create_shortcut במניפסט → permission_denied, '
        'execute לא נקרא', () async {
      // מוודא ש-domain shortcut נאכף בשכבת ה-RPC (לא רק ב-adapter): תוסף שלא
      // הצהיר על ui.create_shortcut נחסם לפני adapter.execute, גם אם ה-DB מאשר.
      final adapter = _FakeAdapter();
      final handler = buildHandler(
        declaredPermissions: const [],
        granted: true,
        adapter: adapter,
      );

      final resp = await handler.handleRpcForTesting(
        _shortcutCreateRequest(),
      ) as Map<String, dynamic>;

      expect(resp['success'], isFalse);
      expect(resp['error']['code'], 'permission_denied');
      expect(adapter.executeCalls, 0);
    });

    group('search.setFieldText / setFieldActionState / endFieldSession', () {
      List<dynamic> request(String method) => [
        {
          'method': method,
          'payload': {'sessionId': 's_1', 'text': 'x', 'state': 'idle'},
        },
      ];
      const methods = [
        'search.setFieldText',
        'search.setFieldActionState',
        'search.endFieldSession',
      ];

      for (final (label, declared, granted) in [
        ('לא הוצהרה', const <String>[], true),
        ('הוצהרה ולא הוענקה', const ['search.field_actions'], false),
      ]) {
        test('הרשאת search.field_actions $label → permission_denied', () async {
          for (final method in methods) {
            final adapter = _FakeAdapter();
            final handler = buildHandler(
              declaredPermissions: declared,
              granted: granted,
              adapter: adapter,
            );
            final resp = await handler.handleRpcForTesting(
              request(method),
            ) as Map<String, dynamic>;
            expect(resp['error']['code'], 'permission_denied', reason: method);
            expect(adapter.executeCalls, 0, reason: method);
          }
        });
      }

      test('עם ההרשאה — מגיע ל-adapter', () async {
        for (final method in methods) {
          final adapter = _FakeAdapter(result: true);
          final handler = buildHandler(
            declaredPermissions: const ['search.field_actions'],
            granted: true,
            adapter: adapter,
          );
          final resp = await handler.handleRpcForTesting(
            request(method),
          ) as Map<String, dynamic>;
          expect(resp['success'], isTrue, reason: method);
          expect(adapter.lastDomain, 'search');
        }
      });
    });

    test(
      'plugin.openOther עם navigation.write בלבד → permission_denied',
      () async {
        // openSelf מסתפק ב-navigation.write; פתיחת תוסף אחר דורשת הרשאה נפרדת,
        // ולכן תוסף ותיק שהצהיר רק על ניווט אינו מקבל אותה בירושה.
        final adapter = _FakeAdapter();
        final handler = buildHandler(
          declaredPermissions: const ['navigation.write'],
          granted: true,
          adapter: adapter,
        );

        final resp = await handler.handleRpcForTesting(
          _openOtherRequest(),
        ) as Map<String, dynamic>;

        expect(resp['success'], isFalse);
        expect(resp['error']['code'], 'permission_denied');
        expect(adapter.executeCalls, 0);
      },
    );

    test(
      'plugin.openOther עם plugin.open_other מוצהרת ומוענקת → execute נקרא',
      () async {
        final adapter = _FakeAdapter(result: true);
        final handler = buildHandler(
          declaredPermissions: const [pluginOpenOtherPermission],
          granted: true,
          adapter: adapter,
        );

        final resp = await handler.handleRpcForTesting(
          _openOtherRequest(),
        ) as Map<String, dynamic>;

        expect(resp['success'], isTrue);
        expect(adapter.lastDomain, 'plugin');
        expect(adapter.lastAction, 'openOther');
      },
    );

    group('feedback.submitBookCorrection', () {
      const request = [
        {'method': 'feedback.submitBookCorrection', 'payload': {}},
      ];

      test('הצהרה חסרה חוסמת את השליחה גם כשההרשאה מוענקת', () async {
        final adapter = _FakeAdapter();
        final handler = buildHandler(
          declaredPermissions: const [],
          granted: true,
          adapter: adapter,
        );

        final response = await handler.handleRpcForTesting(request) as Map;

        expect(response['success'], isFalse);
        expect(response['error']['code'], 'permission_denied');
        expect(adapter.executeCalls, 0);
      });

      for (final grant in [false, null]) {
        test('הרשאה מוצהרת ללא הענקה ($grant) חוסמת את השליחה', () async {
          final adapter = _FakeAdapter();
          final handler = buildHandler(
            declaredPermissions: const ['feedback.send_email'],
            granted: grant,
            adapter: adapter,
          );

          final response = await handler.handleRpcForTesting(request) as Map;

          expect(response['success'], isFalse);
          expect(response['error']['code'], 'permission_denied');
          expect(adapter.executeCalls, 0);
        });
      }

      test('feedback.send_email בלבד מאפשרת שליחה ושומרת את התוצאה', () async {
        const result = {'status': 'queued', 'reportId': 'stable-id'};
        final adapter = _FakeAdapter(result: result);
        final handler = buildHandler(
          declaredPermissions: const ['feedback.send_email'],
          granted: true,
          adapter: adapter,
        );

        final response = await handler.handleRpcForTesting(request) as Map;

        expect(response['success'], isTrue);
        expect(response['data'], result);
        expect(adapter.executeCalls, 1);
        expect(adapter.lastDomain, 'feedback');
        expect(adapter.lastAction, 'submitBookCorrection');
      });

      for (final code in ['error.source_changed', 'error.report_id_conflict']) {
        test('שומרת את קוד השגיאה $code ואת ההודעה', () async {
          const message = 'הדיווח נדחה';
          final adapter = _FakeAdapter(
            errorToThrow: Exception('$code: $message'),
          );
          final handler = buildHandler(
            declaredPermissions: const ['feedback.send_email'],
            granted: true,
            adapter: adapter,
          );

          final response = await handler.handleRpcForTesting(request) as Map;

          expect(response['success'], isFalse);
          expect(response['error']['code'], code);
          expect(response['error']['message'], message);
          expect(adapter.executeCalls, 1);
        });
      }
    });

    test('feedback.report ללא הרשאה כלשהי במניפסט → execute נקרא', () async {
      // גבול האבטחה של report הוא דיאלוג האישור של המשתמש, ולכן היא אינה
      // דורשת הרשאת manifest — בשונה מ-feedback.sendEmail.
      final adapter = _FakeAdapter(result: true);
      final handler = buildHandler(
        declaredPermissions: const [],
        granted: null,
        adapter: adapter,
      );

      final resp = await handler.handleRpcForTesting(
        _feedbackReportRequest(),
      ) as Map<String, dynamic>;

      expect(resp['success'], isTrue);
      expect(adapter.executeCalls, 1);
      expect(adapter.lastDomain, 'feedback');
      expect(adapter.lastAction, 'report');
    });

    test('feedback.hasReporterEmail ללא הרשאה כלשהי → execute נקרא', () async {
      final adapter = _FakeAdapter(result: false);
      final handler = buildHandler(
        declaredPermissions: const [],
        granted: null,
        adapter: adapter,
      );

      final resp = await handler.handleRpcForTesting([
        {'method': 'feedback.hasReporterEmail', 'payload': {}},
      ]) as Map<String, dynamic>;

      expect(resp['success'], isTrue);
      expect(adapter.executeCalls, 1);
      expect(adapter.lastAction, 'hasReporterEmail');
    });

    test('feedback.sendEmail עדיין דורשת feedback.send_email', () async {
      final adapter = _FakeAdapter(result: true);
      final handler = buildHandler(
        declaredPermissions: const [],
        granted: true,
        adapter: adapter,
      );

      final resp = await handler.handleRpcForTesting(
        _feedbackSendEmailRequest(),
      ) as Map<String, dynamic>;

      expect(resp['success'], isFalse);
      expect(resp['error']['code'], 'permission_denied');
      expect(adapter.executeCalls, 0);
    });

    test('app.openUrl ללא app.open_url במניפסט → permission_denied, '
        'execute לא נקרא', () async {
      final adapter = _FakeAdapter();
      final handler = buildHandler(
        declaredPermissions: const [],
        granted: true,
        adapter: adapter,
      );

      final resp = await handler.handleRpcForTesting(
        _openUrlRequest(),
      ) as Map<String, dynamic>;

      expect(resp['success'], isFalse);
      expect(resp['error']['code'], 'permission_denied');
      expect(adapter.executeCalls, 0);
    });

    test('app.openUrl עם app.open_url מוצהרת ומוענקת → execute נקרא', () async {
      final adapter = _FakeAdapter(result: true);
      final handler = buildHandler(
        declaredPermissions: const ['app.open_url'],
        granted: true,
        adapter: adapter,
      );

      final resp = await handler.handleRpcForTesting(
        _openUrlRequest(),
      ) as Map<String, dynamic>;

      expect(resp['success'], isTrue);
      expect(adapter.executeCalls, 1);
      expect(adapter.lastDomain, 'app');
      expect(adapter.lastAction, 'openUrl');
    });

    test(
      'app.getConnectivity ללא הצהרה → מותר (app.info.read הרשאת בסיס)',
      () async {
        final adapter = _FakeAdapter(
          result: const {
            'isOfflineMode': false,
            'hasNetwork': true,
            'isOnline': true,
          },
        );
        final handler = buildHandler(
          declaredPermissions: const [],
          granted: true,
          adapter: adapter,
        );

        final resp = await handler.handleRpcForTesting(
          _getConnectivityRequest(),
        ) as Map<String, dynamic>;

        expect(resp['success'], isTrue);
        expect(adapter.executeCalls, 1);
      },
    );

    test('app.getConnectivity עם app.info.read → execute נקרא', () async {
      final adapter = _FakeAdapter(
        result: const {
          'isOfflineMode': false,
          'hasNetwork': true,
          'isOnline': true,
        },
      );
      final handler = buildHandler(
        declaredPermissions: const ['app.info.read'],
        granted: true,
        adapter: adapter,
      );

      final resp = await handler.handleRpcForTesting(
        _getConnectivityRequest(),
      ) as Map<String, dynamic>;

      expect(resp['success'], isTrue);
      expect(adapter.lastDomain, 'app');
      expect(adapter.lastAction, 'getConnectivity');
      expect(resp['data']['isOnline'], isTrue);
    });

    test('הרשאה הוצהרה והוענקה → הצלחה, adapter.execute נקרא', () async {
      final adapter = _FakeAdapter(result: 'תוכן-הספר');
      final handler = buildHandler(
        declaredPermissions: const [contentPermission],
        granted: true,
        adapter: adapter,
      );

      final resp = await handler.handleRpcForTesting(
        _getBookContentRequest(),
      ) as Map<String, dynamic>;

      expect(resp['success'], isTrue);
      expect(resp['data'], 'תוכן-הספר');
      expect(adapter.executeCalls, 1);
      expect(adapter.lastDomain, 'library');
      expect(adapter.lastAction, 'getBookContent');
    });

    test(
      'ההחרגה ממגביל הקצב חלה רק כשההרשאה הוענקה: מגביל מרוקן + הרשאה מוענקת '
      '→ עדיין מצליח (consume לא נקרא)',
      () async {
        // grantedEarly=true ⇒ exempt=true ⇒ הקוד לא קורא ל-consume כלל.
        final adapter = _FakeAdapter(result: 'תוכן');
        final limiter = _BlockingRateLimiter();
        final handler = buildHandler(
          declaredPermissions: const [contentPermission],
          granted: true,
          adapter: adapter,
          rateLimiter: limiter,
        );

        final resp = await handler.handleRpcForTesting(
          _getBookContentRequest(),
        ) as Map<String, dynamic>;

        expect(
          resp['success'],
          isTrue,
          reason: 'getBookContent עם הרשאה מוענקת מוחרג ממגביל הקצב',
        );
        expect(
          limiter.consumeCalls,
          0,
          reason: 'נתיב מוחרג לא אמור לגעת במגביל הקצב בכלל',
        );
      },
    );

    test('ביטול stream תקין עוקף throttle אך עדיין דורש הרשאת חיפוש', () async {
      final adapter = _FakeAdapter(result: const {'cancelled': true});
      final limiter = _BlockingRateLimiter();
      final handler = buildHandler(
        declaredPermissions: const ['search.fulltext.read'],
        granted: true,
        adapter: adapter,
        rateLimiter: limiter,
      );

      final resp = await handler.handleRpcForTesting(
        _cancelSearchRequest(),
      ) as Map<String, dynamic>;

      expect(resp['success'], isTrue);
      expect(adapter.executeCalls, 1);
      expect(limiter.consumeCalls, 0);

      final deniedAdapter = _FakeAdapter();
      final denied = buildHandler(
        declaredPermissions: const ['search.fulltext.read'],
        granted: false,
        adapter: deniedAdapter,
        rateLimiter: _BlockingRateLimiter(),
      );
      final deniedResp =
          await denied.handleRpcForTesting(_cancelSearchRequest()) as Map;
      expect(deniedResp['error']['code'], 'permission_denied');
      expect(deniedAdapter.executeCalls, 0);
    });

    test('payload דמוי ביטול עם מפתח נוסף אינו עוקף throttle', () async {
      final adapter = _FakeAdapter();
      final limiter = _BlockingRateLimiter();
      final handler = buildHandler(
        declaredPermissions: const ['search.fulltext.read'],
        granted: true,
        adapter: adapter,
        rateLimiter: limiter,
      );

      final resp = await handler.handleRpcForTesting(
        _cancelSearchRequest(includeExtraKey: true),
      ) as Map<String, dynamic>;

      expect(resp['error']['code'], 'error.rate_limited');
      expect(adapter.executeCalls, 0);
      expect(limiter.consumeCalls, 1);
    });

    test('רק payload ביטול מדויק של fetchStream עוקף throttle', () async {
      final adapter = _FakeAdapter(result: const {'cancelled': true});
      final limiter = _BlockingRateLimiter();
      final handler = buildHandler(
        declaredPermissions: const [],
        granted: null,
        adapter: adapter,
        rateLimiter: limiter,
      );

      final cancelled = await handler.handleRpcForTesting(
        _cancelNetworkFetchRequest(),
      ) as Map<String, dynamic>;
      expect(cancelled['success'], isTrue);
      expect(adapter.executeCalls, 1);
      expect(limiter.consumeCalls, 0);

      final fakeCancellation = await handler.handleRpcForTesting(
        _cancelNetworkFetchRequest(includeExtraKey: true),
      ) as Map<String, dynamic>;
      expect(fakeCancellation['error']['code'], 'error.rate_limited');
      expect(adapter.executeCalls, 1);
      expect(limiter.consumeCalls, 1);
    });

    test('תוסף ללא הרשאה מוענקת אינו עוקף את ה-throttle: מגביל מרוקן + הרשאה לא '
        'מוענקת → rate_limited (עובר דרך המגביל)', () async {
      // grantedEarly=false ⇒ exempt=false ⇒ הקריאה עוברת דרך consume, שמרוקן
      // ולכן חוסם. כך תוסף לא-מורשה לא מנצל את ההחרגה כדי לעקוף את ה-throttle.
      final adapter = _FakeAdapter();
      final limiter = _BlockingRateLimiter();
      final handler = buildHandler(
        declaredPermissions: const [contentPermission],
        granted: false,
        adapter: adapter,
        rateLimiter: limiter,
      );

      final resp = await handler.handleRpcForTesting(
        _getBookContentRequest(),
      ) as Map<String, dynamic>;

      expect(resp['success'], isFalse);
      expect(resp['error']['code'], 'error.rate_limited');
      expect(
        limiter.consumeCalls,
        1,
        reason: 'תוסף לא-מורשה חייב לעבור דרך מגביל הקצב, לא לעקוף אותו',
      );
      expect(adapter.executeCalls, 0);
    });
  });

  // ה-adapter מקדד את קוד השגיאה בהודעת ה-Exception (error.<code>: detail).
  // ה-RPC חייב לחשוף אותו כ-code כפי ש-API_REFERENCE.md מבטיח לתוספים — ולא
  // לקבע הכל ל-error.internal. הטסטים האלה רצים על נתיב ה-RPC המלא (לא על
  // adapter.execute ישירות) כי שם מתבצע המיפוי.
  group('ui.showError אחרי קריאה שנדחתה בהרשאה', () {
    List<dynamic> request(String method, Map<String, dynamic> payload) => [
      {'method': method, 'payload': payload},
    ];
    final menuUpdate = request('reader.updateContextMenuItem', {
      'id': 'add-to',
      'patch': <String, dynamic>{},
    });
    List<dynamic> showError(String message) =>
        request('ui.showError', {'message': message});
    const permissionDenialReport =
        'עדכון תפריט "הוסף ל…" נכשל — '
        'update 2/title: permission_denied - '
        'Permission denied: reader.context_menu | '
        'add 2/title: permission_denied - '
        'Permission denied: reader.context_menu | '
        'update 1/title: permission_denied - '
        'Permission denied: reader.context_menu';

    ({
      PluginBridgeHandler handler,
      _FakeAdapter adapter,
      void Function(Duration) advance,
    })
    build({
      List<String> permissions = const ['reader.context_menu', 'ui.feedback'],
    }) {
      var now = DateTime(2026, 12, 7, 18);
      final adapter = _FakeAdapter(result: true);
      final handler = PluginBridgeHandler(
        _buildInstalledPlugin(permissions: permissions),
        adapter: adapter,
        registry: _GrantedRegistry({'ui.feedback'}),
        now: () => now,
      );
      return (
        handler: handler,
        adapter: adapter,
        advance: (d) => now = now.add(d),
      );
    }

    test('אינה מוצגת מיד אחרי permission_denied', () async {
      final t = build();
      final denied = await t.handler.handleRpcForTesting(
        menuUpdate,
      ) as Map<String, dynamic>;
      expect(denied['error']['code'], 'permission_denied');

      final resp = await t.handler.handleRpcForTesting(
        showError(permissionDenialReport),
      ) as Map<String, dynamic>;

      expect(resp['success'], isTrue);
      expect(resp['data'], isFalse);
      expect(t.adapter.executeCalls, 0);
    });

    test('מוצגת כשלא קדמה לה דחייה', () async {
      final t = build();

      final resp = await t.handler.handleRpcForTesting(
        showError('עדכון התפריט נכשל'),
      ) as Map<String, dynamic>;

      expect(resp['data'], isTrue);
      expect(t.adapter.lastAction, 'showError');
    });

    test('שגיאה לא קשורה מוצגת גם אחרי permission_denied', () async {
      final t = build();
      await t.handler.handleRpcForTesting(menuUpdate);

      final resp = await t.handler.handleRpcForTesting(
        showError('שמירת הנתונים נכשלה'),
      ) as Map<String, dynamic>;

      expect(resp['data'], isTrue);
      expect(t.adapter.lastAction, 'showError');
    });

    test('אגרגציה עם שגיאה אחרת מוצגת גם אחרי permission_denied', () async {
      final t = build();
      await t.handler.handleRpcForTesting(menuUpdate);
      const mixedReport =
          'עדכון תפריט נכשל — '
          'update 2/title: permission_denied - '
          'Permission denied: reader.context_menu | '
          'update 3/icon: error.invalid_params - Invalid icon';

      final resp = await t.handler.handleRpcForTesting(
        showError(mixedReport),
      ) as Map<String, dynamic>;

      expect(resp['data'], isTrue);
      expect(t.adapter.lastAction, 'showError');
    });

    test('דחייה בהרשאה אחרת אינה מסתירה את הודעת השגיאה', () async {
      final t = build();
      await t.handler.handleRpcForTesting(menuUpdate);
      const otherPermissionReport =
          'עדכון תפריט נכשל — '
          'update 2/title: permission_denied - '
          'Permission denied: reader.open';

      final resp = await t.handler.handleRpcForTesting(
        showError(otherPermissionReport),
      ) as Map<String, dynamic>;

      expect(resp['data'], isTrue);
      expect(t.adapter.lastAction, 'showError');
    });

    test('הרשאה שלא הוצהרה אינה מפעילה דיכוי', () async {
      final t = build(permissions: const ['ui.feedback']);
      final denied = await t.handler.handleRpcForTesting(
        menuUpdate,
      ) as Map<String, dynamic>;
      expect(
        denied['error']['message'],
        'Missing permission: reader.context_menu',
      );

      final resp = await t.handler.handleRpcForTesting(
        showError(permissionDenialReport),
      ) as Map<String, dynamic>;

      expect(resp['data'], isTrue);
      expect(t.adapter.lastAction, 'showError');
    });

    test('מטען עם שדות נוספים עדיין מגיע לאימות ה-adapter', () async {
      final t = build();
      await t.handler.handleRpcForTesting(menuUpdate);

      final resp = await t.handler.handleRpcForTesting(
        request('ui.showError', {
          'message': permissionDenialReport,
          'unexpected': true,
        }),
      ) as Map<String, dynamic>;

      expect(resp['data'], isTrue);
      expect(t.adapter.lastAction, 'showError');
    });

    test('מוצגת שוב כשעבר זמן מהדחייה', () async {
      final t = build();
      await t.handler.handleRpcForTesting(menuUpdate);
      t.advance(PluginBridgeHandler.permissionDenialErrorQuiet);

      final resp = await t.handler.handleRpcForTesting(
        showError(permissionDenialReport),
      ) as Map<String, dynamic>;

      expect(resp['data'], isTrue);
      expect(t.adapter.executeCalls, 1);
    });
  });

  group('PluginBridgeHandler._handleRpc — מיפוי קודי שגיאה מ-adapter', () {
    // fs.* אינו דורש הרשאת manifest, לכן הקריאה מגיעה ל-execute ללא חסימה.
    List<dynamic> fsDeleteRequest() => [
      {
        'method': 'fs.deleteFile',
        'payload': {'path': '/tmp/x'},
      },
    ];

    PluginBridgeHandler buildHandler(_FakeAdapter adapter) {
      return PluginBridgeHandler(
        _buildInstalledPlugin(),
        adapter: adapter,
        registry: _StubRegistry(true),
      );
    }

    test(
      'Exception עם קידומת error.forbidden מוחזר עם code=error.forbidden',
      () async {
        final handler = buildHandler(
          _FakeAdapter(
            errorToThrow: Exception(
              'error.forbidden: path outside a user-selected folder',
            ),
          ),
        );

        final resp =
            await handler.handleRpcForTesting(fsDeleteRequest()) as Map;

        expect(resp['success'], isFalse);
        expect(resp['error']['code'], 'error.forbidden');
        expect(resp['error']['message'], 'path outside a user-selected folder');
        expect(resp['error']['schemaVersion'], 1);
        expect(resp['error']['retryable'], isFalse);
        expect(resp['error']['category'], 'permission');
      },
    );

    test(
      'קידומת error.invalid_params ו-error.not_found ממופות גם הן',
      () async {
        final invalid = await buildHandler(
          _FakeAdapter(
            errorToThrow: Exception('error.invalid_params: path required'),
          ),
        ).handleRpcForTesting(fsDeleteRequest()) as Map;
        expect(invalid['error']['code'], 'error.invalid_params');

        final notFound = await buildHandler(
          _FakeAdapter(
            errorToThrow: Exception('error.not_found: zip file does not exist'),
          ),
        ).handleRpcForTesting(fsDeleteRequest()) as Map;
        expect(notFound['error']['code'], 'error.not_found');
      },
    );

    test('Exception ללא קידומת מוכרת נשאר error.internal', () async {
      final handler = buildHandler(
        _FakeAdapter(errorToThrow: Exception('משהו נשבר')),
      );

      final resp = await handler.handleRpcForTesting(fsDeleteRequest()) as Map;

      expect(resp['error']['code'], 'error.internal');
    });

    test(
      'TimeoutException פנימי של search.query מוחזר כ-error.timeout',
      () async {
        final handler = PluginBridgeHandler(
          _buildInstalledPlugin(permissions: const ['search.fulltext.read']),
          adapter: _FakeAdapter(errorToThrow: TimeoutException('search')),
          registry: _StubRegistry(true),
        );

        final resp = await handler.handleRpcForTesting([
          {
            'method': 'search.query',
            'payload': {'query': 'בדיקה', '__streamId': 'search_test_1'},
          },
        ]) as Map;

        expect(resp['success'], isFalse);
        expect(resp['error']['code'], 'error.timeout');
      },
    );
  });

  // פעולות הקבצים האישיים (pickUserFile וכו') דורשות הרשאת manifest
  // 'fs.user_files.read', בניגוד ל-extractZip/deleteFile שמגודרות בתיקייה
  // שהמשתמש בחר ולכן אינן דורשות הרשאה.
  group('PluginBridgeHandler._handleRpc — אכיפת fs.user_files.read', () {
    List<dynamic> pickUserFileRequest() => [
      {'method': 'fs.pickUserFile', 'payload': const <String, dynamic>{}},
    ];

    test(
      'pickUserFile ללא ההרשאה במניפסט → permission_denied, execute לא נקרא',
      () async {
        final adapter = _FakeAdapter();
        final handler = PluginBridgeHandler(
          _buildInstalledPlugin(permissions: const []),
          adapter: adapter,
          registry: _StubRegistry(true), // גם אם ה-DB מאשר — ההצהרה חסרה
        );

        final resp =
            await handler.handleRpcForTesting(pickUserFileRequest()) as Map;

        expect(resp['success'], isFalse);
        expect(resp['error']['code'], 'permission_denied');
        expect(adapter.executeCalls, 0);
      },
    );

    test('pickUserFile עם הרשאה מוצהרת ומוענקת → execute נקרא', () async {
      final adapter = _FakeAdapter(result: {'cancelled': true});
      final handler = PluginBridgeHandler(
        _buildInstalledPlugin(permissions: const ['fs.user_files.read']),
        adapter: adapter,
        registry: _StubRegistry(true),
      );

      final resp =
          await handler.handleRpcForTesting(pickUserFileRequest()) as Map;

      expect(resp['success'], isTrue);
      expect(adapter.executeCalls, 1);
      expect(adapter.lastDomain, 'fs');
      expect(adapter.lastAction, 'pickUserFile');
    });

    test('כתיבה דורשת fs.user_files.write, ולא מספיקה הרשאת קריאה', () async {
      for (final method in ['fs.beginBinaryWrite', 'fs.commitUserFileWrite']) {
        final adapter = _FakeAdapter();
        final handler = PluginBridgeHandler(
          // קריאה בלבד: מי שמצהיר על read אינו יכול לכתוב.
          _buildInstalledPlugin(permissions: const ['fs.user_files.read']),
          adapter: adapter,
          registry: _StubRegistry(true),
        );

        final resp = await handler.handleRpcForTesting([
          {'method': method, 'payload': const <String, dynamic>{}},
        ]) as Map;

        expect(resp['success'], isFalse, reason: method);
        expect(resp['error']['code'], 'permission_denied', reason: method);
        expect(adapter.executeCalls, 0, reason: method);
      }
    });

    test('כתיבה עם ההרשאה המוצהרת והמוענקת → execute נקרא', () async {
      final adapter = _FakeAdapter(result: {'cancelled': true});
      final handler = PluginBridgeHandler(
        _buildInstalledPlugin(
          permissions: const ['fs.user_files.read', 'fs.user_files.write'],
        ),
        adapter: adapter,
        registry: _StubRegistry(true),
      );

      final resp = await handler.handleRpcForTesting([
        {
          'method': 'fs.commitUserFileWrite',
          'payload': {'writeToken': 'x'},
        },
      ]) as Map;

      expect(resp['success'], isTrue);
      expect(adapter.lastAction, 'commitUserFileWrite');
    });

    test('commitUserFileWrite אינו כפוף ל-timeout הגנרי', () {
      // הוא ממתין לדיאלוג „שמור בשם”; timeout גנרי היה מחזיר error.timeout
      // בזמן שהמשתמש בוחר תיקייה, אחרי שהבייטים כבר עלו.
      expect(
        PluginBridgeHandler.hasOwnTimeout('fs.commitUserFileWrite'),
        isTrue,
      );
      expect(PluginBridgeHandler.hasOwnTimeout('fs.beginBinaryWrite'), isFalse);
    });

    test(
      'deleteFile נשאר ללא הרשאת manifest (execute נקרא גם בלי הרשאה)',
      () async {
        final adapter = _FakeAdapter(result: true);
        final handler = PluginBridgeHandler(
          _buildInstalledPlugin(permissions: const []),
          adapter: adapter,
          registry: _StubRegistry(null),
        );

        final resp = await handler.handleRpcForTesting([
          {
            'method': 'fs.deleteFile',
            'payload': {'path': '/tmp/x'},
          },
        ]) as Map;

        expect(resp['success'], isTrue);
        expect(adapter.executeCalls, 1);
      },
    );
  });

  // iframe עוין יכול לקרוא ל-otzaria_rpc בלי ה-nonce; אסור שקריאה כזו תסמן
  // "עבודה התחילה" (מחזיק מופע רקע חי) או תעקוף את מגביל הקצב.
  group('PluginBridgeHandler — דחייה לפני onWorkStarted', () {
    test('קריאה ללא nonce תקין אינה מסמנת תחילת עבודה ונספרת במגביל', () async {
      var workStarted = 0;
      var workEnded = 0;
      final limiter = _BlockingRateLimiter();
      final handler = PluginBridgeHandler(
        _buildInstalledPlugin(),
        adapter: _FakeAdapter(),
        registry: _StubRegistry(true),
        rateLimiter: limiter,
        onWorkStarted: () {
          workStarted++;
          return () => workEnded++;
        },
      );

      final resp = await handler.handleRpcForTesting(
        _getBookContentRequest(),
        nonce: 'wrong-nonce',
      ) as Map<String, dynamic>;

      expect(resp['error']['code'], 'error.rate_limited');
      expect(limiter.consumeCalls, 1);
      expect(workStarted, 0);
      expect(workEnded, 0);
    });

    test('קריאה עם nonce תקין מסמנת תחילת עבודה וסיומה', () async {
      var workStarted = 0;
      var workEnded = 0;
      final handler = PluginBridgeHandler(
        _buildInstalledPlugin(permissions: const ['library.content.read']),
        adapter: _FakeAdapter(result: const {'ok': true}),
        registry: _StubRegistry(true),
        onWorkStarted: () {
          workStarted++;
          return () => workEnded++;
        },
      );

      await handler.handleRpcForTesting(_getBookContentRequest());

      expect(workStarted, 1);
      expect(workEnded, 1);
    });

    test('method לא מוכר נספר במגביל הקצב', () async {
      final limiter = _BlockingRateLimiter();
      final handler = PluginBridgeHandler(
        _buildInstalledPlugin(),
        adapter: _FakeAdapter(),
        registry: _StubRegistry(true),
        rateLimiter: limiter,
      );

      final resp = await handler.handleRpcForTesting([
        {'method': 'no.such_method', 'payload': {}},
      ]) as Map<String, dynamic>;

      expect(resp['error']['code'], 'error.rate_limited');
      expect(limiter.consumeCalls, 1);
    });
  });

  group('התאמה בין ההרשאה שנאכפת לזו שהאריזה מסתמכת עליה', () {
    // ההרשאה שנאכפת ב-runtime וזו שהאריזה בודקת מוגדרות בשני מקומות נפרדים,
    // וסטייה ביניהן עוברת אריזה בשקט ונכשלת רק אצל המשתמש.

    /// ההרשאה נגזרת מכתובת היעד (`network.localhost` מול `network.access`)
    /// ולכן נאכפת באדפטר; מפורש ולא `startsWith`, כדי ש-network חדש יחייב
    /// החלטה מודעת.
    const enforcedInAdapter = {
      'network.fetchStream',
      'network.download',
      'network.fetchFile',
    };

    PluginBridgeHandler buildHandler() => PluginBridgeHandler(
      _buildInstalledPlugin(permissions: const []),
      adapter: _FakeAdapter(),
      registry: _StubRegistry(true),
    );

    test('כל method ידוע נאכף בדיוק לפי methodRequiredPermissions', () {
      final handler = buildHandler();
      final expected = PluginExtendedValidator.methodRequiredPermissions;

      final mismatches = <String>[];
      for (final method in PluginExtendedValidator.knownApiMethods) {
        if (enforcedInAdapter.contains(method)) continue;
        final parts = method.split('.');
        if (parts.length != 2) {
          fail('method בעל יותר משני חלקים אינו נתמך בבדיקה: $method');
        }
        final enforced = handler.requiredPermissionForTesting(
          parts[0],
          parts[1],
        );
        if (enforced != expected[method]) {
          mismatches.add(
            '$method: runtime=$enforced, אריזה=${expected[method]}',
          );
        }
      }

      expect(mismatches, isEmpty, reason: mismatches.join('\n'));
    });

    test('אין רשומת הרשאה ל-method שאינו ב-knownApiMethods', () {
      // הכיוון ההפוך של הבדיקה שמעליה, שרצה על knownApiMethods בלבד: רשומה
      // שנוספה למפה בלי להוסיף אותה לקבוצה לא הייתה מבוקרת כלל.
      expect(
        PluginExtendedValidator.methodRequiredPermissions.keys.where(
          (m) => !PluginExtendedValidator.knownApiMethods.contains(m),
        ),
        isEmpty,
      );
    });

    test('הרשאות ה-network נאכפות באדפטר ולא בגשר', () {
      final handler = buildHandler();
      for (final method in enforcedInAdapter) {
        final parts = method.split('.');
        expect(
          handler.requiredPermissionForTesting(parts[0], parts[1]),
          isNull,
          reason: '$method לא אמור להיות מגודר לפי שם ה-method',
        );
      }
    });
  });
  for (final confirmed in [true, false]) {
    testWidgets('ui.showConfirm waits for a slow decision: $confirmed', (
      tester,
    ) async {
      final dialog = Completer<Map<String, bool>>();
      final adapter = _FakeAdapter(result: dialog.future);
      final handler = PluginBridgeHandler(
        _buildInstalledPlugin(permissions: const ['ui.feedback']),
        adapter: adapter,
        registry: _StubRegistry(true),
      );
      Map<String, dynamic>? response;
      final pending = handler
          .handleRpcForTesting([
            {
              'method': 'ui.showConfirm',
              'payload': {'title': 'אישור', 'content': 'שליחה?'},
            },
          ])
          .then((value) => response = value as Map<String, dynamic>);
      await tester.pump();
      await tester.pump(const Duration(seconds: 31));
      expect(response, isNull);
      dialog.complete({'confirmed': confirmed});
      await tester.pump();
      await pending;
      expect(response!['data'], {'confirmed': confirmed});
      expect(adapter.executeCalls, 1);
    });
  }

  // issue #8276: גם הפעולות האלה ממתינות לדיאלוג אישור של המשתמש. timeout
  // גנרי החזיר לתוסף שגיאה כשהדיאלוג עוד פתוח, והתוסף הציג "לא ניתן לפתוח"
  // לצד הדיאלוג — ואם המשתמש אישר אחר כך, הקישור נפתח בכל זאת.
  for (final (method, permission, payload) in [
    ('app.openUrl', 'app.open_url', {'url': 'https://example.com/'}),
    ('shortcut.create', 'ui.create_shortcut', {'label': 'קיצור'}),
    // תאומים: ממתינים לדיאלוג בלי החרגה, כמו ui.showConfirm ו-fs.pickUserFolder.
    ('ui.showWarning', 'ui.feedback', {'title': 'אזהרה', 'content': 'למחוק?'}),
    ('ui.pickFolder', 'fs.folder_access', <String, dynamic>{}),
    ('fs.pickUserFile', 'fs.user_files.read', <String, dynamic>{}),
    ('reader.closeTab', 'reader.open', {'index': 0}),
  ]) {
    testWidgets('$method waits for a slow confirmation (issue #8276)', (
      tester,
    ) async {
      final dialog = Completer<bool>();
      final adapter = _FakeAdapter(result: dialog.future);
      final handler = PluginBridgeHandler(
        _buildInstalledPlugin(permissions: [permission]),
        adapter: adapter,
        registry: _StubRegistry(true),
      );
      Map<String, dynamic>? response;
      final pending = handler
          .handleRpcForTesting([
            {'method': method, 'payload': payload},
          ])
          .then((value) => response = value as Map<String, dynamic>);
      await tester.pump();
      await tester.pump(const Duration(seconds: 31));
      expect(response, isNull, reason: 'התשובה לא תגיע לפני החלטת המשתמש');
      dialog.complete(true);
      await tester.pump();
      await pending;
      expect(response!['data'], isTrue);
      expect(adapter.executeCalls, 1);
    });
  }

  testWidgets('ui.showConfirm keeps the parallel-dialog conflict code', (
    tester,
  ) async {
    final handler = PluginBridgeHandler(
      _buildInstalledPlugin(permissions: const ['ui.feedback']),
      adapter: _FakeAdapter(
        errorToThrow: Exception(
          'error.conflict: כבר פתוח דיאלוג אישור של מופע התוסף.',
        ),
      ),
      registry: _StubRegistry(true),
    );
    final response = await handler.handleRpcForTesting([
      {
        'method': 'ui.showConfirm',
        'payload': {'title': 'אישור', 'content': 'שליחה?'},
      },
    ]);
    expect(response['error']['code'], 'error.conflict');
    expect(response['error']['category'], 'conflict');
  });

  testWidgets('ui.showConfirm still requires permission', (tester) async {
    final adapter = _FakeAdapter(result: true);
    final handler = PluginBridgeHandler(
      _buildInstalledPlugin(permissions: const ['ui.feedback']),
      adapter: adapter,
      registry: _StubRegistry(false),
    );
    final response = await handler.handleRpcForTesting([
      {
        'method': 'ui.showConfirm',
        'payload': {'title': 'אישור', 'content': 'שליחה?'},
      },
    ]);
    expect(response['error']['code'], 'permission_denied');
    expect(adapter.executeCalls, 0);
  });

  for (final printed in [true, false]) {
    testWidgets('reader.printRange waits beyond 30 seconds, printed=$printed', (
      tester,
    ) async {
      final dialog = Completer<Map<String, bool>>();
      final handler = PluginBridgeHandler(
        _buildInstalledPlugin(permissions: const ['reader.open']),
        adapter: _FakeAdapter(result: dialog.future),
        registry: _StubRegistry(true),
      );
      Map<String, dynamic>? response;
      final pending = handler
          .handleRpcForTesting([
            {
              'method': 'reader.printRange',
              'payload': {'bookId': 'ספר', 'startIndex': 0},
            },
          ])
          .then((value) => response = value as Map<String, dynamic>);
      await tester.pump();
      await tester.pump(const Duration(seconds: 31));
      expect(response, isNull);
      dialog.complete({'printed': printed});
      await tester.pump();
      await pending;
      expect(response!['data'], {'printed': printed});
    });
  }
}
