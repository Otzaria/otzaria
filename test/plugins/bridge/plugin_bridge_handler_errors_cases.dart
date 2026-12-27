part of 'plugin_bridge_handler_test.dart';

void _errorAndDecisionTests() {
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
