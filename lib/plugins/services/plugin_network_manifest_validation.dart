import 'dart:convert';

import 'package:otzaria/plugins/models/plugin_network_allowlist.dart';
import 'package:otzaria/plugins/models/plugin_network_permission_mode.dart';

/// בדיקת הצהרות הרשת של תוסף (allowlist מול הרשאות) בזמן הוולידציה.
abstract final class PluginNetworkManifestValidation {
  /// בדיקות network — כל הליקויים כאן מסווגים כ-warnings, כי לפי התיעוד
  /// הרשמי `network.allowlist` הוא "שדה הצהרתי בלבד" (ברירת מחדל `[]`)
  /// וההרשאה בפועל מנוהלת ע"י אוצריא בקוד. אריזה לא תיחסם, אך נציין למפתח
  /// שאם הוא מצהיר על שימוש ברשת — כדאי להצהיר במפורש לאן.
  ///
  /// החריג הוא תוסף שדורש [pluginStrictNetworkPermissionsVersion] ומעלה:
  /// שם `network.localhost` ו-`network.access` נפרדות לחלוטין, ויעד בלי ההרשאה
  /// שלו ייחסם בכל מקרה — לכן חוסר התאמה בין ה-allowlist להרשאות הוא שגיאה.
  static void validate(
    Map<String, dynamic> manifestJson,
    Set<String> declaredPermissions,
    List<String> errors,
    List<String> warnings,
  ) {
    final network = manifestJson['network'];
    final networkEnabled = network is Map && network['enabled'] == true;
    if (network is Map &&
        network['required'] != null &&
        network['required'] is! bool) {
      errors.add('network.required חייב להיות true או false');
    }
    final networkRequested =
        networkEnabled ||
        declaredPermissions.contains('network.access') ||
        declaredPermissions.contains('network.localhost');
    if (!networkRequested) return;

    final allowlistRaw = network is Map ? network['allowlist'] : null;
    if (allowlistRaw is! List || allowlistRaw.isEmpty) {
      warnings.add(
        'התוסף מבקש גישת רשת (network.access / network.localhost / network.enabled) אך network.allowlist ריק. השדה הוא הצהרתי בלבד (התיעוד בפועל מוגדר באוצריא), אך מומלץ לפרט את הכתובות שבהן התוסף עושה שימוש לטובת שקיפות מול המשתמש',
      );
      return;
    }
    final minAppVersion = manifestJson['minAppVersion'];
    final strictVersion =
        minAppVersion is String &&
        pluginUsesStrictNetworkPermissions(minAppVersion);
    final localEntries = <String>[];
    final remoteEntries = <String>[];
    final urlPattern = RegExp(r'^https?://', caseSensitive: false);
    // כתובת שנראית מקומית אך אינה בצורה הקנונית (127.1, 127.10.10.1,
    // localhost.) אינה מזוהה כמקומית — ולכן אין לספור אותה כיעד אינטרנט.
    // שם מארח רגיל שמתחיל ב-localhost או ב-127 (localhost.example.com) הוא
    // יעד אינטרנט לכל דבר.
    final localLooking = RegExp(
      r'^(localhost\.|127(\.\d+){1,3}\.?)$',
      caseSensitive: false,
    );
    for (final raw in allowlistRaw) {
      if (raw is! String) {
        warnings.add(
          'כתובת לא תקינה ב-network.allowlist: ${jsonEncode(raw)} (מומלץ http(s) URL מלא, או שם host מקומי כמו 127.0.0.1)',
        );
        continue;
      }
      final trimmed = raw.trim();
      // host חשוף ל-loopback (127.0.0.1 / localhost) תקין — מתיר כל פורט
      // על אותו host עבור שירות מקומי (network.localhost).
      if (isLoopbackHost(trimmed)) {
        localEntries.add(trimmed);
        continue;
      }
      if (!urlPattern.hasMatch(trimmed)) {
        warnings.add(
          'כתובת לא תקינה ב-network.allowlist: ${jsonEncode(raw)} (מומלץ http(s) URL מלא, או שם host מקומי כמו 127.0.0.1)',
        );
        continue;
      }
      if (trimmed.contains('*')) {
        warnings.add('network.allowlist אינו תומך ב-wildcard: $trimmed');
      }
      final host = Uri.tryParse(trimmed)?.host ?? '';
      if (host.isEmpty) continue;
      if (isLoopbackHost(host)) {
        localEntries.add(trimmed);
      } else if (localLooking.hasMatch(host)) {
        warnings.add(
          'הכתובת $trimmed אינה מזוהה כמקומית — לשירות מקומי יש לכתוב '
          'localhost או 127.0.0.x בכתיבה עשרונית מלאה (למשל 127.0.0.1)',
        );
      } else {
        remoteEntries.add(trimmed);
      }
    }

    // תוסף ש-network.enabled שלו כבוי חסום ממילא; אין טעם להתריע על הרשאות.
    if (strictVersion && !networkEnabled) return;
    final declaresLocal = declaredPermissions.contains('network.localhost');
    final declaresRemote = declaredPermissions.contains('network.access');
    const strictVersionLabel = pluginStrictNetworkPermissionsVersion;
    if (localEntries.isNotEmpty && !declaresLocal) {
      final what =
          'ה-network.allowlist כולל יעד מקומי (${localEntries.join(', ')}) '
          'אך ההרשאה "network.localhost" לא הוצהרה';
      if (strictVersion) {
        errors.add(
          '$what. בתוסף שדורש אוצריא $strictVersionLabel ומעלה '
          '"network.access" היא גישה לאינטרנט בלבד ואינה מכסה יעד מקומי',
        );
      } else if (declaresRemote) {
        warnings.add(
          '$what. כרגע "network.access" מכסה אותו, אך מאוצריא '
          '$strictVersionLabel הוא ייחסם — הצהר גם על "network.localhost"',
        );
      } else {
        warnings.add('$what, ולכן היעד המקומי ייחסם');
      }
    }
    if (remoteEntries.isNotEmpty && !declaresRemote) {
      final what =
          'ה-network.allowlist כולל יעד אינטרנט (${remoteEntries.join(', ')}) '
          'אך ההרשאה "network.access" לא הוצהרה';
      if (strictVersion) {
        errors.add(
          '$what. "network.localhost" היא גישה למחשב המקומי בלבד ואינה '
          'מתירה גישה לאינטרנט',
        );
      } else {
        warnings.add(
          '$what. "network.localhost" אינה מתירה גישה לאינטרנט, ולכן '
          'היעד ייחסם',
        );
      }
    }
  }
}
