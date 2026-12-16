import 'dart:async';

import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/plugins/models/installed_plugin.dart';
import 'package:otzaria/plugins/models/plugin_manifest.dart';
import 'package:otzaria/plugins/models/plugin_permission_grant.dart';
import 'package:otzaria/plugins/models/plugin_valid_permissions.dart';
import 'package:otzaria/plugins/repository/plugin_registry_repository.dart';
import 'package:otzaria/plugins/services/plugin_webview_permission_gate.dart';

InstalledPlugin _plugin({List<String> permissions = const []}) =>
    InstalledPlugin(
      pluginId: 'p1',
      name: 'P1',
      version: '1.0.0',
      installPath: '/tmp/p1',
      entrypointPath: 'index.html',
      enabled: true,
      pinned: false,
      manifest: PluginManifest.fromJson({
        'id': 'p1',
        'name': 'P1',
        'version': '1.0.0',
        'entrypoint': 'index.html',
        'permissions': permissions,
      }),
      installedAt: DateTime(2026),
      updatedAt: DateTime(2026),
    );

PermissionRequest _request(List<PermissionResourceType> resources) =>
    PermissionRequest(
      origin: WebUri('file:///C:/plugins/p1/index.html'),
      resources: resources,
    );

class _FakeRegistry implements PluginRegistryRepository {
  _FakeRegistry({this.grants = const {}, this.throwOnRead = false});

  final Map<String, bool> grants;
  final bool throwOnRead;

  /// ההענקות שהשער כתב — `setPermission` של המאגר האמיתי.
  final List<String> written = [];

  @override
  Future<bool?> getPermission(String pluginId, String permission) async {
    if (throwOnRead) throw StateError('DB unavailable');
    return grants[permission];
  }

  @override
  Future<void> setPermission(
    String pluginId,
    String permission,
    bool granted,
  ) async {
    written.add('$permission=$granted');
  }

  @override
  Future<List<PluginPermissionGrant>> getPluginPermissions(String id) async =>
      [];

  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

Future<PermissionResponseAction?> _ask({
  required List<PermissionResourceType> resources,
  List<String> manifest = const [],
  Map<String, bool> grants = const {},
  bool throwOnRead = false,
}) async {
  final response = await PluginWebViewPermissionGate.respond(
    plugin: _plugin(permissions: manifest),
    request: _request(resources),
    registry: _FakeRegistry(grants: grants, throwOnRead: throwOnRead),
  );
  return response.action;
}

/// שואל שמתעד כל שאלה ועונה [answer].
class _Asker {
  _Asker(this.answer);

  final bool answer;
  final List<String> asked = [];

  Future<bool> call(InstalledPlugin plugin, String permission) async {
    asked.add('${plugin.pluginId}:$permission');
    return answer;
  }
}

Future<PermissionResponseAction?> _askWithPrompt({
  required List<PermissionResourceType> resources,
  required _Asker asker,
  _FakeRegistry? registry,
  List<String> manifest = const [pluginClipboardReadPermission],
}) async {
  final response = await PluginWebViewPermissionGate.respond(
    plugin: _plugin(permissions: manifest),
    request: _request(resources),
    registry: registry ?? _FakeRegistry(),
    askUser: asker.call,
  );
  return response.action;
}

void main() {
  // לא `const`: המחלקה המחוללת של `PermissionResourceType` אינה חושפת
  // מופעים const, ולכן רשימה const שלהם אינה מתקמפלת.
  final clipboard = [PermissionResourceType.CLIPBOARD_READ];

  group('requiredPermissionFor', () {
    test('קריאת לוח דורשת את ההרשאה שהמשתמש מאשר', () {
      expect(
        PluginWebViewPermissionGate.requiredPermissionFor(
          PermissionResourceType.CLIPBOARD_READ,
        ),
        pluginClipboardReadPermission,
      );
    });

    test('מניית הגופנים דורשת את ההרשאה שהמשתמש מאשר', () {
      expect(
        PluginWebViewPermissionGate.requiredPermissionFor(
          PermissionResourceType.LOCAL_FONTS,
        ),
        pluginLocalFontsPermission,
      );
    });

    test('יכולת שאינה ממופה אינה נפתחת לתוספים', () {
      for (final resource in [
        PermissionResourceType.CAMERA,
        PermissionResourceType.MICROPHONE,
        PermissionResourceType.GEOLOCATION,
        PermissionResourceType.FILE_READ_WRITE,
        PermissionResourceType.UNKNOWN,
      ]) {
        expect(
          PluginWebViewPermissionGate.requiredPermissionFor(resource),
          isNull,
          reason: resource.toValue(),
        );
      }
    });

    test('כל הרשאה שהשער ממפה היא הרשאה תקפה — שומר על שגיאת כתיב', () {
      for (final permission
          in PluginWebViewPermissionGate.requirements.values) {
        expect(pluginValidPermissions, contains(permission));
      }
    });
  });

  group('respond', () {
    test('הוצהר במניפסט והוענק בפועל — מאושר', () async {
      expect(
        await _ask(
          resources: clipboard,
          manifest: const [pluginClipboardReadPermission],
          grants: const {pluginClipboardReadPermission: true},
        ),
        PermissionResponseAction.GRANT,
      );
    });

    test('מניית גופנים: הוצהר והוענק — מאושר, ובלי הצהרה — נדחה', () async {
      final fonts = [PermissionResourceType.LOCAL_FONTS];
      expect(
        await _ask(
          resources: fonts,
          manifest: const [pluginLocalFontsPermission],
          grants: const {pluginLocalFontsPermission: true},
        ),
        PermissionResponseAction.GRANT,
      );
      // הענקה לבדה אינה מספיקה: בלי הצהרה במניפסט אין למשתמש מה לאשר.
      expect(
        await _ask(
          resources: fonts,
          grants: const {pluginLocalFontsPermission: true},
        ),
        PermissionResponseAction.DENY,
      );
    });

    test('הוצהר אבל המשתמש עוד לא החליט — נדחה', () async {
      // `getPermission` מחזיר `null` כשאין החלטה שמורה. „טרם הוחלט” אינו
      // „אושר”, וזו אותה סמנטיקה שגשר התוסף אוכף על כל קריאת RPC.
      expect(
        await _ask(
          resources: clipboard,
          manifest: const [pluginClipboardReadPermission],
        ),
        PermissionResponseAction.DENY,
      );
    });

    test('הוצהר והמשתמש כיבה — נדחה', () async {
      expect(
        await _ask(
          resources: clipboard,
          manifest: const [pluginClipboardReadPermission],
          grants: const {pluginClipboardReadPermission: false},
        ),
        PermissionResponseAction.DENY,
      );
    });

    test('הוענק אך לא הוצהר במניפסט — נדחה', () async {
      // הענקה ללא הצהרה היא שארית: התוסף הסיר את ההרשאה מהמניפסט והרשומה
      // בבסיס הנתונים נשארה. המניפסט הוא מה שהמשתמש ראה כשאישר.
      expect(
        await _ask(
          resources: clipboard,
          grants: const {pluginClipboardReadPermission: true},
        ),
        PermissionResponseAction.DENY,
      );
    });

    test('יכולת שאינה ממופה נדחית גם לתוסף עם כל ההרשאות', () async {
      expect(
        await _ask(
          resources: [PermissionResourceType.CAMERA],
          manifest: const [pluginClipboardReadPermission],
          grants: const {pluginClipboardReadPermission: true},
        ),
        PermissionResponseAction.DENY,
      );
    });

    test('בקשה בלי משאבים אינה „הכול מותר”', () async {
      expect(
        await _ask(
          resources: [],
          manifest: const [pluginClipboardReadPermission],
          grants: const {pluginClipboardReadPermission: true},
        ),
        PermissionResponseAction.DENY,
      );
    });

    test('בקשה מרובת משאבים נדחית כשמשאב אחד אינו מותר', () async {
      // ב-Windows יש משאב אחד לכל בקשה, אבל ב-Android יש רשימה — ואישור
      // הרשימה כולה בגלל משאב אחד שאושר הוא בדיוק הדליפה שאין לה גדר.
      expect(
        await _ask(
          resources: [
            PermissionResourceType.CLIPBOARD_READ,
            PermissionResourceType.CAMERA,
          ],
          manifest: const [pluginClipboardReadPermission],
          grants: const {pluginClipboardReadPermission: true},
        ),
        PermissionResponseAction.DENY,
      );
    });

    test('כשל בקריאת ההענקה נדחה, ואינו זורק', () async {
      // חריגה כאן הייתה משאירה את ה-deferral של WebView2 פתוח — דף שממתין
      // לתשובה שלא תבוא.
      expect(
        await _ask(
          resources: clipboard,
          manifest: const [pluginClipboardReadPermission],
          throwOnRead: true,
        ),
        PermissionResponseAction.DENY,
      );
    });

    test('התשובה מחזירה את המשאבים שנשאלו — Android נשען עליהם', () async {
      final response = await PluginWebViewPermissionGate.respond(
        plugin: _plugin(permissions: const [pluginClipboardReadPermission]),
        request: _request(clipboard),
        registry: _FakeRegistry(
          grants: const {pluginClipboardReadPermission: true},
        ),
      );
      expect(response.resources, clipboard);
    });
  });

  group('בקשת הרשאה בזמן השימוש (issue #6988)', () {
    setUp(PluginWebViewPermissionGate.resetSessionDecisionsForTesting);

    test('כבויה בברירת המחדל ולא הוחלטה — נשאל, ואישור מעניק וממשיך', () async {
      final asker = _Asker(true);
      final registry = _FakeRegistry();
      expect(
        await _askWithPrompt(
          resources: clipboard,
          asker: asker,
          registry: registry,
        ),
        PermissionResponseAction.GRANT,
      );
      expect(asker.asked, ['p1:$pluginClipboardReadPermission']);
      expect(registry.written, ['$pluginClipboardReadPermission=true']);
    });

    test('המשתמש כיבה בידיים — אין שאלה, נדחה', () async {
      final asker = _Asker(true);
      expect(
        await _askWithPrompt(
          resources: clipboard,
          asker: asker,
          registry: _FakeRegistry(
            grants: const {pluginClipboardReadPermission: false},
          ),
        ),
        PermissionResponseAction.DENY,
      );
      expect(asker.asked, isEmpty);
    });

    test('"לא עכשיו" — נדחה, ואין שאלה שנייה באותו סשן', () async {
      final asker = _Asker(false);
      final registry = _FakeRegistry();
      for (var i = 0; i < 2; i++) {
        expect(
          await _askWithPrompt(
            resources: clipboard,
            asker: asker,
            registry: registry,
          ),
          PermissionResponseAction.DENY,
        );
      }
      expect(asker.asked, hasLength(1));
      expect(registry.written, isEmpty);
    });

    test('בקשות במקביל פותחות שאלה אחת', () async {
      final asker = _Asker(true);
      final registry = _FakeRegistry();
      final results = await Future.wait([
        _askWithPrompt(resources: clipboard, asker: asker, registry: registry),
        _askWithPrompt(resources: clipboard, asker: asker, registry: registry),
      ]);
      expect(results, everyElement(PermissionResponseAction.GRANT));
      expect(asker.asked, hasLength(1));
    });

    test('הרשאה שאינה כבויה בברירת המחדל אינה נשאלת', () async {
      // מניית גופנים מוענקת בהתקנה; `null` כאן הוא תוסף בלי החלטה שמורה,
      // לא החלטה שנדחתה בגלל ברירת מחדל.
      final asker = _Asker(true);
      expect(
        await _askWithPrompt(
          resources: [PermissionResourceType.LOCAL_FONTS],
          asker: asker,
          manifest: const [pluginLocalFontsPermission],
        ),
        PermissionResponseAction.DENY,
      );
      expect(asker.asked, isEmpty);
    });

    test('לא הוצהרה במניפסט — אין שאלה', () async {
      final asker = _Asker(true);
      expect(
        await _askWithPrompt(
          resources: clipboard,
          asker: asker,
          manifest: const [],
        ),
        PermissionResponseAction.DENY,
      );
      expect(asker.asked, isEmpty);
    });

    // Windows/WebView2: הדיאלוג לקח את הפוקוס מה-WebView, ו-Chromium דוחה את
    // readText() שהמתין לתשובה ב-"Document is not focused" (בדיקה 16.12).
    test('אחרי "אשר" הפוקוס חוזר ל-WebView לפני שההרשאה מוחזרת', () async {
      final events = <String>[];
      final response = await PluginWebViewPermissionGate.respond(
        plugin: _plugin(permissions: const [pluginClipboardReadPermission]),
        request: _request(clipboard),
        registry: _FakeRegistry(),
        askUser: (plugin, permission) async {
          events.add('ask');
          return true;
        },
        returnFocus: () async {
          await Future<void>.delayed(Duration.zero);
          events.add('focus');
        },
      );
      events.add('respond ${response.action}');
      expect(events, [
        'ask',
        'focus',
        'respond ${PermissionResponseAction.GRANT}',
      ]);
    });

    test('בלי שאלה או אחרי "לא עכשיו" — הפוקוס לא מוזז', () async {
      var focusCalls = 0;
      Future<void> returnFocus() async => focusCalls++;
      for (final (stored, answer) in [(true, true), (null, false)]) {
        await PluginWebViewPermissionGate.respond(
          plugin: _plugin(permissions: const [pluginClipboardReadPermission]),
          request: _request(clipboard),
          registry: _FakeRegistry(
            grants: {pluginClipboardReadPermission: ?stored},
          ),
          askUser: (plugin, permission) async => answer,
          returnFocus: returnFocus,
        );
      }
      expect(focusCalls, 0);
    });

    test('רק הרשאות פעולה כבויות בברירת המחדל נשאלות, לא הרשאות קבועות', () {
      expect(pluginRuntimePromptPermissions, {pluginClipboardReadPermission});
      for (final persistent in [
        pluginRunOnStartupPermission,
        pluginStartupContributionsPermission,
        pluginBackgroundKeepAlivePermission,
        pluginNetworkAccessPermission,
      ]) {
        expect(pluginRuntimePromptPermissions, isNot(contains(persistent)));
      }
    });
  });

  // Windows/WebView2: ‏Chromium מחזיר "" ל-readText() שהמתין לדיאלוג יותר
  // מ-5 שניות (WebContentsImpl::HasRecentInteraction, kMaxInterval = 5s),
  // כי ההענקה החד-פעמית של PermissionRequested אינה נשמרת. הקריאה עוברת לכן
  // דרך המארח: אותו שער הרשאות, ואת הטקסט קורא Flutter (בדיקה 16.12).
  group('קריאת הלוח דרך המארח (issue #6988)', () {
    setUp(PluginWebViewPermissionGate.resetSessionDecisionsForTesting);

    Future<Map<String, Object?>> read({
      required _Asker asker,
      _FakeRegistry? registry,
      List<String> manifest = const [pluginClipboardReadPermission],
      List<String>? events,
      Future<String?> Function()? readClipboard,
    }) {
      return PluginWebViewPermissionGate.readClipboardText(
        isMainFrame: true,
        plugin: _plugin(permissions: manifest),
        registry: registry ?? _FakeRegistry(),
        askUser: asker.call,
        returnFocus: () async => events?.add('focus'),
        readClipboard:
            readClipboard ??
            () async {
              events?.add('read');
              return 'טקסט בלוח';
            },
      );
    }

    test('אישור איטי — אותה קריאה מקבלת את הטקסט, אחרי החזרת הפוקוס', () async {
      final events = <String>[];
      final answer = Completer<bool>();
      final result = PluginWebViewPermissionGate.readClipboardText(
        isMainFrame: true,
        plugin: _plugin(permissions: const [pluginClipboardReadPermission]),
        registry: _FakeRegistry(),
        askUser: (plugin, permission) {
          events.add('ask');
          return answer.future;
        },
        returnFocus: () async => events.add('focus'),
        readClipboard: () async {
          events.add('read');
          return 'טקסט בלוח';
        },
      );
      // המשתמש עדיין קורא את הדיאלוג: עוד אין קריאה מהלוח.
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(events, ['ask']);
      answer.complete(true);
      expect(await result, {'ok': true, 'text': 'טקסט בלוח'});
      expect(events, ['ask', 'focus', 'read']);
    });

    test('הענקה שמורה — בלי שאלה ובלי הזזת פוקוס', () async {
      final asker = _Asker(true);
      final events = <String>[];
      expect(
        await read(
          asker: asker,
          events: events,
          registry: _FakeRegistry(
            grants: const {pluginClipboardReadPermission: true},
          ),
        ),
        {'ok': true, 'text': 'טקסט בלוח'},
      );
      expect(asker.asked, isEmpty);
      expect(events, ['read']);
    });

    test('"לא עכשיו" — נדחה בלי קריאה, ואין שאלה שנייה באותו סשן', () async {
      final asker = _Asker(false);
      final events = <String>[];
      final registry = _FakeRegistry();
      for (var i = 0; i < 2; i++) {
        expect(
          await read(asker: asker, events: events, registry: registry),
          {'ok': false},
        );
      }
      expect(asker.asked, hasLength(1));
      expect(events, isEmpty);
      expect(registry.written, isEmpty);
    });

    test('כבויה בידיים או לא הוצהרה — נדחה בלי שאלה ובלי קריאה', () async {
      final asker = _Asker(true);
      final events = <String>[];
      expect(
        await read(
          asker: asker,
          events: events,
          registry: _FakeRegistry(
            grants: const {pluginClipboardReadPermission: false},
          ),
        ),
        {'ok': false},
      );
      expect(
        await read(asker: asker, events: events, manifest: const []),
        {'ok': false},
      );
      expect(asker.asked, isEmpty);
      expect(events, isEmpty);
    });

    test('כשל בקריאת הלוח נדחה, ואינו זורק', () async {
      expect(
        await read(
          asker: _Asker(true),
          registry: _FakeRegistry(
            grants: const {pluginClipboardReadPermission: true},
          ),
          readClipboard: () async => throw StateError('clipboard busy'),
        ),
        {'ok': false},
      );
    });

    // ב-Windows ה-bridge מוזרק גם ל-iframe (pluginScriptsForMainFrameOnly
    // כבוי), ותוכן צד ג' בתוך התוסף יכול לקרוא ל-handler ישירות.
    test('iframe — נדחה בלי שאלה ובלי קריאה, גם כשההרשאה ניתנה', () async {
      for (final grants in [
        const <String, bool>{},
        const {pluginClipboardReadPermission: true},
      ]) {
        final asker = _Asker(true);
        var read = false;
        expect(
          await PluginWebViewPermissionGate.readClipboardText(
            isMainFrame: false,
            plugin: _plugin(permissions: const [pluginClipboardReadPermission]),
            registry: _FakeRegistry(grants: grants),
            askUser: asker.call,
            readClipboard: () async {
              read = true;
              return 'סיסמה';
            },
          ),
          {'ok': false},
        );
        expect(asker.asked, isEmpty);
        expect(read, isFalse);
      }
    });

    test('לוח בלי טקסט — מחרוזת ריקה, כמו readText() של הדפדפן', () async {
      expect(
        await read(
          asker: _Asker(true),
          registry: _FakeRegistry(
            grants: const {pluginClipboardReadPermission: true},
          ),
          readClipboard: () async => null,
        ),
        {'ok': true, 'text': ''},
      );
    });
  });

  group('declaresPermission', () {
    test('הרשאת בסיס נחשבת מוצהרת גם בלי רשומה במניפסט', () {
      expect(
        PluginWebViewPermissionGate.declaresPermission(
          _plugin(),
          pluginBaselinePermissions.first,
        ),
        isTrue,
      );
    });

    test('הצהרה ותיקה מכסה הרשאה שפוצלה ממנה', () {
      final legacy = pluginLegacyPermissionAliases.entries.first;
      expect(
        PluginWebViewPermissionGate.declaresPermission(
          _plugin(permissions: [legacy.value]),
          legacy.key,
        ),
        isTrue,
      );
    });
  });
}
