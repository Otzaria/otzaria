part of 'plugin_bridge_handler_test.dart';

void _rpcTests() {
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

  // args מגיע ל-callback כ-dynamic: הרחבה עליו נכשלת רק בזמן ריצה (#8537).
  test('ה-callback הרשום של otzaria_rpc מחזיר לדף את התשובה', () async {
    final controller = _HandlersController();
    final handler = PluginBridgeHandler(
      _buildInstalledPlugin(permissions: const ['plugin.storage.read']),
      adapter: _FakeAdapter(result: 'ערך'),
      registry: _StubRegistry(true),
    )..register(controller);
    final callback = controller.handlers['otzaria_rpc']!;

    // flutter_inappwebview מעביר רשימת ארגומנטים רק ל-callback כזה.
    expect(callback, isA<JavaScriptHandlerCallback>());
    final reply = await callback([
      {
        'nonce': handler.bridgeNonce,
        'method': 'storage.get',
        'payload': const {'key': 'k'},
      },
    ]);

    expect(
      JavaScriptHandlerJsonResult.encode(reply),
      jsonEncode(PluginRpcResponse.success('ערך').toJson()),
    );
    expect(await callback(<dynamic>[]), isA<JavaScriptHandlerJsonResult>());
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
}
