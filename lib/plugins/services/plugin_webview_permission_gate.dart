import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:otzaria/plugins/models/installed_plugin.dart';
import 'package:otzaria/plugins/models/plugin_valid_permissions.dart';
import 'package:otzaria/plugins/repository/plugin_registry_repository.dart';
import 'package:otzaria/plugins/services/plugin_runtime_dispatcher.dart';
import 'package:otzaria/plugins/storage/plugin_system_database.dart';

/// שואל את המשתמש אם לאשר ל-[plugin] את [permission]; `true` = אושר.
typedef PluginPermissionAsker = Future<bool> Function(
  InstalledPlugin plugin,
  String permission,
);

/// שער בקשות ההרשאה של WebView התוספים.
///
/// יכולת מאושרת רק לאחר הצהרה במניפסט והענקה מפורשת של המשתמש; היתר נדחה ונרשם
/// בלוג הריצה של התוסף. הרשאת פעולה שטרם הוחלט עליה
/// ([pluginRuntimePromptPermissions]) נשאלת ברגע הבקשה (issue #6988).
class PluginWebViewPermissionGate {
  const PluginWebViewPermissionGate._();

  /// `pluginId|permission` שהמשתמש ענה עליהם "לא עכשיו" בסשן הזה.
  static final Set<String> _declinedThisSession = {};

  /// שאלה פתוחה לכל `pluginId|permission` — בקשות במקביל ממתינות לאותה תשובה.
  static final Map<String, Future<bool>> _pendingAsks = {};

  @visibleForTesting
  static void resetSessionDecisionsForTesting() {
    _declinedThisSession.clear();
    _pendingAsks.clear();
  }

  /// משתמשים בערך המחרוזת כי `PermissionResourceType.==` אינו סימטרי.
  static const Map<String, String> requirements = {
    'CLIPBOARD_READ': pluginClipboardReadPermission,
    'LOCAL_FONTS': pluginLocalFontsPermission,
  };

  /// התשובה לבקשה של [request], אחרי בדיקת המניפסט וההענקה שנשמרה.
  ///
  /// [returnFocus] נקרא כשהמשתמש אישר עכשיו בדיאלוג, לפני שההענקה מוחזרת:
  /// הדיאלוג לקח את הפוקוס מה-WebView, ו-Chromium דוחה בקשה שהמתינה לתשובה
  /// כשהמסמך אינו ממוקד ("Document is not focused", Windows/WebView2).
  ///
  /// אינה זורקת: חריגה כאן משאירה את ה-deferral של WebView2 פתוח, כלומר דף
  /// שממתין לתשובה שלא תבוא.
  static Future<PermissionResponse> respond({
    required InstalledPlugin plugin,
    required PermissionRequest request,
    required PluginRegistryRepository registry,
    PluginPermissionAsker? askUser,
    Future<void> Function()? returnFocus,
  }) async {
    try {
      final decision = await _decide(
        resources: request.resources,
        plugin: plugin,
        registry: registry,
        askUser: askUser,
      );
      if (decision.granted) {
        // פוקוס הוא נוחות: כשל בו לא יהפוך את האישור לדחייה.
        if (decision.askedUser) await returnFocus?.call().catchError((_) {});
        return PermissionResponse(
          resources: request.resources,
          action: PermissionResponseAction.GRANT,
        );
      }
      _logDenial(
        plugin,
        request.resources.map((r) => r.toValue()).join(', '),
        request.origin,
        decision.missingPermission,
      );
    } catch (e) {
      debugPrint(
        'PluginWebViewPermissionGate: החלטה נכשלה לתוסף '
        '${plugin.pluginId} — נדחה. $e',
      );
    }
    return PermissionResponse(
      resources: request.resources,
      action: PermissionResponseAction.DENY,
    );
  }

  /// קריאת טקסט מהלוח בשביל `navigator.clipboard.readText()` של דף התוסף,
  /// אחרי אותה החלטה שמקבלת בקשת `CLIPBOARD_READ` של ה-WebView (issue #6988).
  ///
  /// ב-WebView2 הקריאה של הדפדפן מקבלת "" כשהאישור בדיאלוג לקח יותר מ-5
  /// שניות: Chromium מתיר קריאה רק בתוך 5 שניות מהלחיצה
  /// (`WebContentsImpl::HasRecentInteraction`) או עם הרשאה שמורה בפרופיל
  /// (`ChromeContentBrowserClient::IsClipboardPasteAllowed`), וההענקה של
  /// `PermissionRequested` היא חד-פעמית. כאן הטקסט נקרא ב-Flutter, כך שהקריאה
  /// שפתחה את הדיאלוג מקבלת אותו בכל זמן אישור.
  ///
  /// ב-Windows ה-bridge של flutter_inappwebview מוזרק גם ל-iframe, כך שתוכן
  /// צד ג' שהתוסף מטמיע יכול לקרוא ל-handler. הוא לא יקרא את הלוח בשם התוסף:
  /// קריאה שלא מהמסגרת הראשית ([isMainFrame] כפי שה-WebView מדווח) נדחית
  /// בלי שאלה.
  ///
  /// מחזיר `{'ok': true, 'text': …}`, או `{'ok': false}` כשהקריאה לא הותרה או
  /// נכשלה. אינה זורקת.
  static Future<Map<String, Object?>> readClipboardText({
    required bool isMainFrame,
    required InstalledPlugin plugin,
    required PluginRegistryRepository registry,
    PluginPermissionAsker? askUser,
    Future<void> Function()? returnFocus,
    Future<String?> Function()? readClipboard,
  }) async {
    if (!isMainFrame) {
      _logDenial(plugin, 'CLIPBOARD_READ', 'iframe', null);
      return const {'ok': false};
    }
    try {
      final decision = await _decide(
        resources: [PermissionResourceType.CLIPBOARD_READ],
        plugin: plugin,
        registry: registry,
        askUser: askUser,
      );
      if (!decision.granted) {
        _logDenial(
          plugin,
          'CLIPBOARD_READ',
          'navigator.clipboard.readText',
          decision.missingPermission,
        );
        return const {'ok': false};
      }
      if (decision.askedUser) await returnFocus?.call().catchError((_) {});
      final text = await (readClipboard ?? _readSystemClipboardText)();
      return {'ok': true, 'text': text ?? ''};
    } catch (e) {
      debugPrint(
        'PluginWebViewPermissionGate: קריאת הלוח נכשלה לתוסף '
        '${plugin.pluginId}. $e',
      );
      return const {'ok': false};
    }
  }

  static Future<String?> _readSystemClipboardText() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    return data?.text;
  }

  static Future<_Decision> _decide({
    required List<PermissionResourceType> resources,
    required InstalledPlugin plugin,
    required PluginRegistryRepository registry,
    PluginPermissionAsker? askUser,
  }) async {
    // בקשה בלי משאבים אינה "הכול מותר" אלא בקשה שאין מה לאשר בה.
    if (resources.isEmpty) return const _Decision.denied(null);

    var askedUser = false;
    for (final resource in resources) {
      final permission = requiredPermissionFor(resource);
      if (permission == null) return _Decision.denied(resource.toValue());
      if (!declaresPermission(plugin, permission)) {
        return _Decision.denied(permission);
      }
      final stored = await registry.getPermission(plugin.pluginId, permission);
      if (stored == true) continue;
      if (stored == null &&
          askUser != null &&
          await _askOnce(plugin, permission, registry, askUser)) {
        askedUser = true;
        continue;
      }
      return _Decision.denied(permission);
    }
    return _Decision.granted(askedUser: askedUser);
  }

  /// שואל פעם אחת בסשן על הרשאת פעולה שטרם הוחלט עליה; אישור נשמר כהענקה.
  static Future<bool> _askOnce(
    InstalledPlugin plugin,
    String permission,
    PluginRegistryRepository registry,
    PluginPermissionAsker askUser,
  ) {
    if (!pluginRuntimePromptPermissions.contains(permission)) {
      return Future.value(false);
    }
    final key = '${plugin.pluginId}|$permission';
    if (_declinedThisSession.contains(key)) return Future.value(false);
    final pending = _pendingAsks[key];
    if (pending != null) return pending;
    final asked = _ask(plugin, permission, key, registry, askUser);
    _pendingAsks[key] = asked;
    asked.whenComplete(() => _pendingAsks.remove(key)).ignore();
    return asked;
  }

  static Future<bool> _ask(
    InstalledPlugin plugin,
    String permission,
    String key,
    PluginRegistryRepository registry,
    PluginPermissionAsker askUser,
  ) async {
    if (!await askUser(plugin, permission)) {
      _declinedThisSession.add(key);
      return false;
    }
    await registry.setPermission(plugin.pluginId, permission, true);
    // כמו הענקה ממסך ההרשאות: מטמון ההרשאות מתרענן והתוסף מקבל את הרשימה.
    final dispatcher = PluginRuntimeDispatcher.instance
      ..invalidatePlugin(plugin.pluginId);
    unawaited(
      Future(() => registry.getGrantedPermissionNames(plugin.pluginId))
          .then(
            (granted) => dispatcher.dispatchStateEventToPlugin(
              plugin.pluginId,
              'plugin.permissions_changed',
              {'permissions': granted},
            ),
          )
          .catchError((Object _) {}),
    );
    return true;
  }

  /// ההרשאה שנדרשת ל-[resource], או `null` כשהיכולת אינה נפתחת לתוספים.
  @visibleForTesting
  static String? requiredPermissionFor(PermissionResourceType resource) {
    return requirements[resource.toValue()];
  }

  /// האם המניפסט הצהיר על [permission].
  ///
  /// כולל את אליאס התאימות לאחור, כמו ב-`PluginBridgeHandler`: תוסף ותיק
  /// שהצהיר על ההרשאה שממנה זו פוצלה אינו נשבר בעדכון.
  @visibleForTesting
  static bool declaresPermission(InstalledPlugin plugin, String permission) {
    final declared = plugin.manifest.permissions;
    return pluginBaselinePermissions.contains(permission) ||
        declared.contains(permission) ||
        declared.contains(pluginLegacyPermissionAliases[permission]);
  }

  static void _logDenial(
    InstalledPlugin plugin,
    String resources,
    Object source,
    String? missing,
  ) {
    final reason = missing == null
        ? 'היכולת אינה נפתחת לתוספים'
        : 'חסרה ההרשאה $missing';
    final message = 'בקשת הרשאת WebView נדחתה [$resources] מ-$source: $reason';
    debugPrint('PluginWebViewPermissionGate [${plugin.pluginId}]: $message');
    // fire-and-forget, כמו כל כתיבה ללוג הריצה.
    unawaited(
      PluginSystemDatabase.instance.writeLog(plugin.pluginId, 'warn', message),
    );
  }
}

class _Decision {
  final bool granted;

  /// ההרשאה שחסרה, או `null` כשהיכולת עצמה אינה ממופה.
  final String? missingPermission;

  /// ההענקה ניתנה עכשיו בדיאלוג, ולא מהחלטה שמורה.
  final bool askedUser;

  const _Decision.granted({required this.askedUser})
    : granted = true,
      missingPermission = null;

  const _Decision.denied(this.missingPermission)
    : granted = false,
      askedUser = false;
}
