part of 'plugin_bridge_handler_test.dart';

void _permissionTests() {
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
}
