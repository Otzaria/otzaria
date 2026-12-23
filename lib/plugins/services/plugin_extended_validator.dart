import 'dart:convert';
import 'dart:io';

import 'package:otzaria/plugins/models/plugin_book_filter.dart';
import 'package:otzaria/plugins/models/plugin_api_catalog.dart';

import 'package:flutter/foundation.dart';
import 'package:otzaria/plugins/declarative/compiler/declarative_program_compiler.dart';
import 'package:otzaria/plugins/declarative/compiler/declarative_selection_action.dart';
import 'package:otzaria/plugins/declarative/compiler/declarative_toolbar_template_compiler.dart';
import 'package:otzaria/plugins/declarative/models/declarative_program.dart';
import 'package:otzaria/plugins/models/plugin_library_book_provider.dart';
import 'package:otzaria/plugins/models/plugin_manifest.dart';
import 'package:otzaria/plugins/models/plugin_network_allowlist.dart';
import 'package:otzaria/plugins/models/plugin_network_permission_mode.dart';
import 'package:otzaria/plugins/models/plugin_search_dialog_item.dart';
import 'package:otzaria/plugins/models/plugin_search_field_action.dart';
import 'package:otzaria/plugins/models/plugin_startup_contributions.dart';
import 'package:otzaria/plugins/models/plugin_toolbar_item.dart';
import 'package:otzaria/plugins/models/plugin_valid_permissions.dart';
import 'package:otzaria/plugins/models/plugin_when_condition.dart';
import 'package:otzaria/plugins/services/context_menu_registry.dart';
import 'package:otzaria/plugins/services/plugin_design_rules.dart';
import 'package:otzaria/plugins/services/plugin_settings_access_policy.dart';
import 'package:otzaria/plugins/services/plugin_external_editions_registry.dart';
import 'package:otzaria/plugins/services/plugin_toolbar_registry.dart';
import 'package:otzaria/plugins/utils/plugin_icon_resolver.dart';
import 'package:otzaria/plugins/utils/plugin_version_utils.dart';
import 'package:path/path.dart' as p;

/// תוצאת ולידציה מורחבת לתוסף.
///
/// `errors` — חסומה (האריזה לא תושלם).
/// `warnings` — מציגה הודעה אך מאפשרת אריזה.
/// `design` — תאימות עיצוב (לפי `DESIGN_GUIDE.md` של Otzaria).
class PluginValidationReport {
  final List<String> errors;
  final List<String> warnings;
  final DesignComplianceReport design;

  const PluginValidationReport({
    required this.errors,
    required this.warnings,
    required this.design,
  });

  bool get hasErrors => errors.isNotEmpty;
  bool get hasWarnings => warnings.isNotEmpty;
}

class DesignComplianceReport {
  final bool compliant;
  final List<String> violations;

  const DesignComplianceReport({
    required this.compliant,
    required this.violations,
  });
}

/// אירועי lifecycle ו-events נתמכים.
const Set<String> _knownEvents = {
  'plugin.boot',
  'plugin.ready',
  'plugin.suspended',
  'plugin.resumed',
  'theme.changed',
  'navigation.changed',
  'reader.current_book_changed',
  'reader.current_ref_changed',
  'reader.selection_changed',
  'reader.sectionContentChanged',
  'reader.fixedPageChanged',
  'reader.correctionSessionChanged',
  'reader.correctionSessionEnded',
  'reader.context_menu_item_clicked',
  'reader.toolbar_item_clicked',
  'reader.textReaderNavigate',
  'reader.textReaderCommand',
  'reader.inBookSearch.requested',
  'ui.messageClicked',
  // מצב המסך המלא של החלון השתנה; הרשאת בסיס, ללא הצהרה (מ-0.9.99).
  'ui.fullscreenChanged',
  'plugin.page_opened',
  'contextMenu.itemClicked',
  'contextMenu.colorClicked',
  'calendar.date_changed',
  'calendar.city_changed',
  'workspace.changed',
  'settings.changed',
  'network.downloadProgress',
  'plugin.permissions_changed',
  'app.command',
  'search.requested',
  // אירוע שידור: חיפוש טקסט מלא באוצריא הסתיים, עם המונה הסופי.
  'search.completed',
  // אירוע ממוקד מ-PluginExternalSearchService: בקשת חיפוש חיצוני ממסך
  // החיפוש המובנה. תוסף-ספק מצהיר עליו ב-activationEvents כדי שהבקשה
  // תעיר מנוע רקע במקום לפתוח את דף התוסף.
  'search.external.requested',
  // אירוע ממוקד מ-PluginLibraryBooksRegistry: המשתמש בחר ספר של הספק
  // במסך הספרייה, והתוסף הוא שפותח אותו.
  'library.providerBook.openRequested',
  'findRef.external.requested',
  'findRef.external.openRequested',
  'findRef.external.cancelled',
  // אירועים ממוקדים מ-PluginSearchFieldSessionService: לחיצה על כפתור
  // התוסף בשדה חיפוש, בקשת עצירה, וסיום הסשן.
  'search.fieldAction.invoked',
  'search.fieldAction.stopRequested',
  'search.fieldAction.ended',
};

/// שדות שמורים שאינם API methods (כדי שלא ייתפסו ב-shorthand scanner).
const Set<String> _reservedHolderFields = {
  'call',
  'on',
  'off',
  'emit',
  'once',
  'use',
  'init',
  'setup',
  'ready',
};

class PluginExtendedValidator {
  /// נתוני הקטלוג לבדיקות התאמה מול תיעוד ה-SDK.
  @visibleForTesting
  static Map<String, String> get methodMinVersions =>
      Map.unmodifiable(pluginApiMinVersions);

  @visibleForTesting
  static Set<String> get knownApiMethods => pluginApiKnownMethods;

  @visibleForTesting
  static Map<String, String> get methodRequiredPermissions =>
      Map.unmodifiable(pluginApiValidationPermissions);

  /// מבצע ולידציה מורחבת על תיקיית התוסף.
  ///
  /// תואם ללוגיקה ב-`C:\Otzaria_Website\src\lib\pluginValidation.js`.
  /// [manifest] חייב להיות תקני (`PluginManifest.fromJson` עבר בהצלחה).
  /// [directoryPath] null = אין קבצים לסרוק (תוסף שמוגש משרת פיתוח).
  static PluginValidationReport validate({
    required PluginManifest manifest,
    required Map<String, dynamic> manifestJson,
    required String? directoryPath,
  }) {
    final errors = <String>[];
    final warnings = <String>[];

    final declaredPermissions = manifest.permissions.toSet();

    _validateNetwork(manifestJson, declaredPermissions, errors, warnings);
    _validateStartupContributions(
      manifest,
      manifestJson,
      declaredPermissions,
      errors,
      warnings,
    );
    _checkNameVsToolTabTitle(manifestJson, warnings);
    _validateToolTabFlags(manifest, manifestJson, errors);
    _validateHeadless(manifest, manifestJson, declaredPermissions, errors);

    final files = directoryPath == null
        ? const <String, File>{}
        : _collectScannableFiles(directoryPath);
    final apiUsage = <String, Set<String>>{};
    final eventUsage = <String, Set<String>>{};

    for (final entry in files.entries) {
      final relName = entry.key;
      if (!_isCodeLikeFile(relName)) continue;
      String text;
      try {
        text = entry.value.readAsStringSync();
      } catch (_) {
        continue;
      }
      final scan = _scanCodeForApiUsage(
        _markupFileRe.hasMatch(relName) ? _withoutHtmlComments(text) : text,
      );
      for (final method in scan.methods) {
        apiUsage.putIfAbsent(method, () => <String>{}).add(relName);
      }
      for (final ev in scan.events) {
        eventUsage.putIfAbsent(ev, () => <String>{}).add(relName);
      }
    }

    for (final entry in apiUsage.entries) {
      final method = entry.key;
      if (pluginApiKnownMethods.contains(method) ||
          pluginApiUndocumentedMethods.contains(method)) {
        continue;
      }
      warnings.add(
        'קריאה ל-API לא מוכר: $method (קבצים: ${entry.value.join(', ')})',
      );
    }

    for (final entry in eventUsage.entries) {
      final ev = entry.key;
      if (_knownEvents.contains(ev)) continue;
      warnings.add(
        'רישום ל-event לא מוכר: $ev (קבצים: ${entry.value.join(', ')})',
      );
    }

    // Cross-check: method משומש אך ההרשאה לא הוכרזה.
    for (final method in apiUsage.keys) {
      final required = pluginApiValidationPermissions[method];
      if (required == null) continue;
      // הרשאות בסיס ניתנות אוטומטית — אין צורך בהצהרה.
      if (pluginBaselinePermissions.contains(required)) continue;
      if (declaredPermissions.contains(required)) continue;
      // הצהרה ותיקה מכסה הרשאה שפוצלה ממנה (ui.feedback → fs.folder_access).
      if (declaredPermissions.contains(
        pluginLegacyPermissionAliases[required],
      )) {
        continue;
      }
      // קריאות רשת מסתפקות גם ב-network.localhost
      // (גישה לשירות מקומי), לא רק ב-network.access.
      if (required == 'network.access' &&
          declaredPermissions.contains('network.localhost')) {
        continue;
      }
      warnings.add(
        'התוסף משתמש ב-$method אך לא ביקש את ההרשאה "$required" ב-manifest',
      );
    }

    // הרשאת בסיס שהוצהרה — מיותרת; מומלץ להסיר בהזדמנות.
    for (final permission in declaredPermissions) {
      if (pluginBaselinePermissions.contains(permission)) {
        warnings.add(
          'ההרשאה "$permission" ניתנת כיום אוטומטית לכל תוסף — '
          'אפשר להסירה מה-manifest',
        );
      }
    }

    // הרשאה שלא הייתה קיימת בגרסת המינימום תפיל את ההתקנה באוצריא ישנה.
    if (declaredPermissions.contains(pluginFolderAccessPermission)) {
      int? cmp;
      try {
        cmp = PluginVersionUtils.compareCoreVersions(
          _folderAccessPermissionMinVersion,
          manifest.minAppVersion,
        );
      } on PluginVersionFormatException {
        cmp = null; // minAppVersion לא חוקי — נתפס ב-PluginManifestValidator.
      }
      if (cmp != null && cmp > 0) {
        errors.add(
          'ההרשאה "$pluginFolderAccessPermission" קיימת החל מגרסה '
          '$_folderAccessPermissionMinVersion, אך minAppVersion שהוצהר הוא '
          '${manifest.minAppVersion}. עדכן את minAppVersion ל-'
          '$_folderAccessPermissionMinVersion לפחות',
        );
      }
    }

    // Cross-check: method חדש מ-minAppVersion שהוצהר — שגיאה חוסמת. תוסף שקורא
    // ל-API שלא היה קיים בגרסת המינימום שלו יקרוס אצל משתמש בגרסה כזו.
    _checkMethodVersions(apiUsage, manifest.minAppVersion, errors);

    // Cross-check: event subscription דורש הרשאת events.subscribe:X.
    for (final ev in eventUsage.keys) {
      final eventPerm = 'events.subscribe:$ev';
      if (!pluginValidPermissions.contains(eventPerm)) continue;
      if (pluginBaselinePermissions.contains(eventPerm)) continue;
      if (!declaredPermissions.contains(eventPerm)) {
        warnings.add(
          'רישום ל-event "$ev" דורש את ההרשאה "$eventPerm" שלא הוכרזה ב-manifest',
        );
      }
    }

    // האירוע search.completed נוסף ב-0.9.99; באוצריא ישנה ההרשאה אינה מוכרת
    // והאירוע לא יגיע, ולכן הוא נאכף מול minAppVersion.
    if (eventUsage.containsKey('search.completed') ||
        declaredPermissions.contains('events.subscribe:search.completed')) {
      _requireMinVersion(
        manifest,
        _searchCompletedMinVersion,
        'האירוע search.completed',
        errors,
      );
    }

    if (eventUsage.containsKey('network.downloadProgress')) {
      _requireMinVersion(
        manifest,
        '0.9.99',
        'האירוע network.downloadProgress',
        errors,
      );
    }

    if (declaredPermissions.contains(pluginSemanticReadPermission)) {
      _requireMinVersion(
        manifest,
        _semanticMinVersion,
        'החיפוש החכם (semantic.*)',
        errors,
      );
    }

    final design = _checkDesignCompliance(files);

    return PluginValidationReport(
      errors: errors,
      warnings: warnings,
      design: design,
    );
  }

  /// מצליב כל method בשימוש מול גרסת המינימום שבה התווסף. כל method חדש
  /// מ-[minAppVersion] מתווסף כ-error חוסם, עם הנחיה לעדכן את minAppVersion.
  static void _checkMethodVersions(
    Map<String, Set<String>> apiUsage,
    String minAppVersion,
    List<String> errors,
  ) {
    for (final entry in apiUsage.entries) {
      final method = entry.key;
      final since = pluginApiMinVersions[method];
      if (since == null) continue;
      final int cmp;
      try {
        cmp = PluginVersionUtils.compareCoreVersions(since, minAppVersion);
      } on PluginVersionFormatException {
        continue; // minAppVersion לא חוקי — נתפס ב-PluginManifestValidator.
      }
      if (cmp > 0) {
        errors.add(
          'התוסף משתמש ב-$method הקיים החל מגרסה $since, אך minAppVersion '
          'שהוצהר הוא $minAppVersion. עדכן את minAppVersion ל-$since לפחות '
          '(קבצים: ${entry.value.join(', ')})',
        );
      }
    }
  }

  // ===== Manifest checks =====

  /// הגרסה שבה נוסף מנגנון contributes.startup — נאכף מול minAppVersion.
  static const String _startupContributionsMinVersion = '0.9.96';
  static const String _folderAccessPermissionMinVersion = '0.9.97';
  static const String _multipleInstancesMinVersion = '0.9.99';
  static const String _declarativeProgramsMinVersion = '0.9.96';

  /// פקודות דקלרטיביות שנוספו אחרי מנגנון ה-programs — נאכפות מול minAppVersion.
  static const Map<String, String> _commandMinVersions = {
    'data.choose': '0.9.97',
    'settings.get': '0.9.97',
    'storage.get': '0.9.97',
  };

  /// פעולות דקלרטיביות (action בפקדים) שנוספו מאוחר — נאכפות מול minAppVersion.
  static const Map<String, String> _actionMinVersions = {
    'storage.set': '0.9.97',
    'storage.remove': '0.9.97',
    'localService.post': '0.9.98',
  };
  static const String _contextMenuActionMinVersion = '0.9.97';
  static const String _searchSubmitRoutingMinVersion = '0.9.97';
  static const String _searchResultsActionMinVersion = '0.9.98.3';
  static const String _searchResultsActionIconMinVersion = '0.9.99';
  static const String _searchUiOptionsMinVersion = '0.9.98.3';
  static const String _searchFilterLabelsMinVersion = '0.9.99';
  static const String _searchCompletedMinVersion = '0.9.99';
  static const String _semanticMinVersion = '0.9.99';
  static const String _boundToolbarOpenPluginMinVersion = '0.9.98.1';

  /// מסנני הספר ([PluginBookFilter]) בפקדים, בפריטי תפריט ההקשר ובחיפוש.
  static const String _bookFiltersMinVersion = '0.9.99';

  /// פריט שמסנן בפועל, באזורים שבהם מארח ישן מתעלם ממפתח לא מוכר.
  static bool _declaresBookFilter(Map<String, dynamic> item) => PluginBookFilter
      .fields
      .map((field) => item[field])
      .any((value) => value != null && !(value is List && value.isEmpty));

  /// אוצריא ישנה מתעלמת ממסנני הספר או דוחה את הפריט, ולכן הצהרה עליהם
  /// מחייבת גרסה שמכירה אותם. `bookUids` של ספר אישי שייך למחשב אחד בלבד.
  static void _validateBookFilters(
    PluginManifest manifest,
    String category,
    List<Map<String, dynamic>> items,
    List<String> errors,
    List<String> warnings, {
    bool keysRequireVersion = false,
  }) {
    if (!items.any(
      (item) => keysRequireVersion
          ? PluginBookFilter.fields.any(item.containsKey)
          : _declaresBookFilter(item),
    )) {
      return;
    }
    _requireMinVersion(
      manifest,
      _bookFiltersMinVersion,
      '$category: המסנן bookTypes/bookSources/bookUids/bookCategories',
      errors,
    );
    for (final item in items) {
      final uids = item[PluginBookFilter.uidsField];
      if (uids is! List) continue;
      for (final uid in uids.whereType<String>()) {
        if (RegExp(r'^(id|ext|db):').hasMatch(uid.trim())) continue;
        warnings.add(
          'contributes.startup.$category: המזהה "$uid" ב-bookUids אינו מזהה '
          'של ספר בספרייה, ולא יתאים לאותו ספר אצל משתמשים אחרים',
        );
      }
    }
  }

  static const String _externalEditionsMinVersion = '0.9.97';
  static const String _libraryBooksMinVersion = '0.9.98';
  static const String _storageReferenceMinVersion = '0.9.98';
  static const String _whenConditionMinVersion = '0.9.97';
  static const String _headlessMinVersion = '0.9.98';
  static const String _searchFieldActionsMinVersion = '0.9.98.1';
  static const String _searchFieldActionWhenMinVersion = '0.9.99';

  /// `newTab` בלחצן או בפריט תפריט הקשר פותח מופע נוסף של התוסף, ולכן דורש
  /// `allowMultipleInstances`. הדרישה ל-`openPlugin` ולסוג הערך נבדקת בניתוח
  /// הפריט עצמו.
  static void _validateNewTabItems(
    PluginManifest manifest,
    String field,
    List<Map<String, dynamic>> items,
    List<String> errors,
  ) {
    bool usesNewTab(Object? item) {
      if (item is! Map) return false;
      if (item['newTab'] == true) return true;
      final children = item['children'];
      return children is List && children.any(usesNewTab);
    }

    if (manifest.allowMultipleInstances || !items.any(usesNewTab)) return;
    errors.add(
      'contributes.startup.$field: newTab דורש '
      'contributes.toolTab.allowMultipleInstances: true',
    );
  }

  /// בודק את הדגלים של `contributes.toolTab`, כרגע `allowMultipleInstances`:
  /// חייב להיות בוליאני, והצהרה עליו מחייבת `minAppVersion` מתאים.
  static void _validateToolTabFlags(
    PluginManifest manifest,
    Map<String, dynamic> manifestJson,
    List<String> errors,
  ) {
    final contributes = manifestJson['contributes'];
    final toolTab = contributes is Map ? contributes['toolTab'] : null;
    if (toolTab is! Map) return;
    final raw = toolTab['allowMultipleInstances'];
    if (raw != null && raw is! bool) {
      errors.add(
        'contributes.toolTab.allowMultipleInstances חייב להיות true או false',
      );
      return;
    }
    if (!manifest.allowMultipleInstances) return;
    try {
      if (PluginVersionUtils.compareCoreVersions(
            _multipleInstancesMinVersion,
            manifest.minAppVersion,
          ) >
          0) {
        errors.add(
          'contributes.toolTab.allowMultipleInstances נתמך החל מגרסה '
          '$_multipleInstancesMinVersion, אך minAppVersion שהוצהר הוא '
          '${manifest.minAppVersion}. אוצריא ישנה מתעלמת מ-newTab ורק ממקדת '
          'את הכרטיסייה הקיימת. עדכן את minAppVersion',
        );
      }
    } on PluginVersionFormatException {
      // minAppVersion נבדק ב-PluginManifestValidator.
    }
  }

  /// תוסף ללא ממשק רץ רק כשמנוע הרקע מתעורר, ואין לו דף שאפשר לפתוח במקומו.
  /// לכן תוסף שאין לו דרך להתעורר, או שמפנה לדף שלו, נחסם כבר בהתקנה.
  static void _validateHeadless(
    PluginManifest manifest,
    Map<String, dynamic> manifestJson,
    Set<String> declaredPermissions,
    List<String> errors,
  ) {
    final raw = manifestJson['headless'];
    if (raw != null && raw is! bool) {
      errors.add('השדה headless חייב להיות true או false');
      return;
    }
    if (!manifest.headless) return;

    try {
      if (PluginVersionUtils.compareCoreVersions(
            _headlessMinVersion,
            manifest.minAppVersion,
          ) >
          0) {
        errors.add(
          'תוסף ללא ממשק (headless) נתמך החל מגרסה $_headlessMinVersion, אך '
          'minAppVersion שהוצהר הוא ${manifest.minAppVersion}. עדכן את '
          'minAppVersion',
        );
      }
    } on PluginVersionFormatException {
      // minAppVersion לא חוקי — נתפס ב-PluginManifestValidator.
    }

    if (manifest.startup?.hasInitialActivationTrigger != true) {
      errors.add(
        'לתוסף ללא ממשק (headless) אין שום דרך לפעול: יש להצהיר ב-'
        'contributes.startup על activationEvents, או על פקד או פריט תפריט '
        'שמפעילים את התוסף',
      );
    }
    if (!declaredPermissions.contains(pluginRunOnStartupPermission)) {
      errors.add(
        'תוסף ללא ממשק (headless) חייב לבקש את ההרשאה '
        '"$pluginRunOnStartupPermission" — בלעדיה המנוע שלו לעולם לא מתעורר',
      );
    }
    final contributes = manifestJson['contributes'];
    if (contributes is Map && contributes['toolTab'] != null) {
      errors.add(
        'תוסף ללא ממשק (headless) אינו מוצג ככרטיסייה — הסירו את '
        'contributes.toolTab',
      );
    }
    if (_containsTrueKey(
      contributes is Map ? contributes['startup'] : null,
      const {
        'openPlugin',
        'openPluginOnSubmit',
      },
    )) {
      errors.add(
        'תוסף ללא ממשק (headless) אינו יכול להשתמש ב-openPlugin או '
        'ב-openPluginOnSubmit — אין לו דף לפתוח',
      );
    }
  }

  static bool _containsTrueKey(Object? node, Set<String> keys) {
    if (node is Map) {
      for (final entry in node.entries) {
        if (keys.contains(entry.key) && entry.value == true) return true;
        if (_containsTrueKey(entry.value, keys)) return true;
      }
    } else if (node is List) {
      return node.any((child) => _containsTrueKey(child, keys));
    }
    return false;
  }

  /// ולידציית תנאי `when`: סכימה, מפתח הגדרה קריא וגרסת מינימום. מפתח
  /// חסום מוערך כ-false בזמן ריצה, ולכן נחשב לשגיאה כבר בהתקנה.
  static void _validateWhenConditions(
    PluginManifest manifest,
    PluginStartupContributions startup,
    Map<String, dynamic> startupMap,
    List<String> errors,
  ) {
    var hasWhen = false;
    void validateRaw(String field, Object? raw) {
      if (raw == null) return;
      hasWhen = true;
      try {
        final condition = PluginWhenCondition.fromJson(raw);
        for (final key in condition.settingKeys) {
          if (!PluginSettingsAccessPolicy.isReadable(key)) {
            errors.add(
              'contributes.startup.$field: when קורא הגדרה שאינה '
              'זמינה לתוספים ("$key")',
            );
          }
        }
      } on PluginWhenConditionException catch (error) {
        errors.add('contributes.startup.$field: when לא תקין: $error');
      }
    }

    final categories = {
      'toolbarItems': startup.toolbarItems,
      'contextMenuItems': startup.contextMenuItems,
      'searchDialogItems': startup.searchDialogItems,
      'libraryBooks': startup.libraryBooks,
    };
    for (final entry in categories.entries) {
      for (final item in entry.value) {
        validateRaw(entry.key, item['when']);
      }
    }
    final events = startupMap['activationEvents'];
    if (events is List) {
      for (final entry in events) {
        if (entry is Map) validateRaw('activationEvents', entry['when']);
      }
    }
    if (!hasWhen) return;
    try {
      if (PluginVersionUtils.compareCoreVersions(
            _whenConditionMinVersion,
            manifest.minAppVersion,
          ) >
          0) {
        errors.add(
          'תנאי when נתמך החל מגרסה $_whenConditionMinVersion, אך '
          'minAppVersion שהוצהר הוא ${manifest.minAppVersion}',
        );
      }
    } on PluginVersionFormatException {
      // minAppVersion נבדק ב-PluginManifestValidator.
    }
  }

  static void _validateSearchFieldActions(
    PluginManifest manifest,
    PluginStartupContributions startup,
    Set<String> declaredPermissions,
    List<String> errors,
    List<String> warnings,
  ) {
    const field = 'contributes.startup.searchFieldActions';
    if (!declaredPermissions.contains(pluginSearchFieldActionsPermission)) {
      errors.add(
        '$field דורש את ההרשאה "$pluginSearchFieldActionsPermission" '
        'ב-manifest',
      );
    }
    if (startup.searchFieldActions.length >
        PluginSearchFieldAction.maxActionsPerPlugin) {
      errors.add(
        '$field מוגבל ל-${PluginSearchFieldAction.maxActionsPerPlugin} כפתורים',
      );
    }
    try {
      if (PluginVersionUtils.compareCoreVersions(
            _searchFieldActionsMinVersion,
            manifest.minAppVersion,
          ) >
          0) {
        errors.add(
          '$field נתמך החל מגרסה $_searchFieldActionsMinVersion, אך '
          'minAppVersion שהוצהר הוא ${manifest.minAppVersion}',
        );
      }
    } on PluginVersionFormatException {
      // minAppVersion נבדק ב-PluginManifestValidator.
    }
    final ids = <String>{};
    var usesNewOptions = false;
    var usesFilterLabels = false;
    for (final item in startup.searchFieldActions) {
      try {
        final parsed = PluginSearchFieldAction.fromPayload(item);
        if (!ids.add(parsed.id)) errors.add('$field מכיל מזהה כפול');
        usesNewOptions =
            usesNewOptions ||
            item.containsKey('visibleWhen') ||
            item.containsKey('mode') ||
            item.containsKey('libraryOnlyIcon');
        usesFilterLabels =
            usesFilterLabels ||
            item.containsKey('pluginOnlyLabel') ||
            item.containsKey('libraryOnlyLabel');
        if (parsed.isProviderBooksFilter) {
          if (!declaredPermissions.contains(
            pluginLibraryBooksProvidePermission,
          )) {
            errors.add(
              '$field עם mode "providerBooksFilter" דורש את ההרשאה '
              '"$pluginLibraryBooksProvidePermission" ב-manifest',
            );
          }
          if (startup.libraryBooks.isEmpty) {
            errors.add(
              '$field עם mode "providerBooksFilter" דורש '
              'contributes.startup.libraryBooks',
            );
          }
        }
        // תנאי פגום נדחה כבר בפרסינג; כאן רק מפתח הגדרה שחסום לתוספים, שמוערך
        // כ-false בזמן ריצה (כמו ב-_validateWhenConditions).
        for (final key in parsed.when?.settingKeys ?? const <String>{}) {
          if (!PluginSettingsAccessPolicy.isReadable(key)) {
            errors.add(
              '$field: when קורא הגדרה שאינה זמינה לתוספים ("$key")',
            );
          }
        }
        for (final name in PluginSearchFieldAction.unknownFieldNames(item)) {
          warnings.add('$field: שדה החיפוש "$name" אינו מוכר ולא יוצג');
        }
        for (final blocked in parsed.fieldsBlockedByBookFilter) {
          warnings.add(
            '$field: הכפתור "${parsed.id}" לא יוצג בשדה "${blocked.name}", '
            'שאין בו מה לבדוק מול מסנני הספר. הסר את השדה מ-fields',
          );
        }
        for (final icon in [
          parsed.icon,
          parsed.activeIcon,
          parsed.libraryOnlyIcon,
        ].nonNulls) {
          if (pluginIconFromName(icon) == null) {
            warnings.add('$field: האייקון "$icon" אינו מוכר');
          }
        }
      } on PluginSearchFieldActionException catch (error) {
        errors.add('$field לא תקין: $error');
      }
    }
    if (usesNewOptions) {
      _requireMinVersion(
        manifest,
        _searchUiOptionsMinVersion,
        '$field: visibleWhen, mode ו-libraryOnlyIcon',
        errors,
      );
    }
    if (usesFilterLabels) {
      _requireMinVersion(
        manifest,
        _searchFilterLabelsMinVersion,
        '$field: pluginOnlyLabel ו-libraryOnlyLabel',
        errors,
      );
    }
    if (startup.searchFieldActions.any((item) => item.containsKey('when'))) {
      _requireMinVersion(
        manifest,
        _searchFieldActionWhenMinVersion,
        '$field: when',
        errors,
      );
    }
    _validateBookFilters(
      manifest,
      'searchFieldActions',
      startup.searchFieldActions,
      errors,
      warnings,
      keysRequireVersion: true,
    );
    // כפתור סינון אינו שולח אירוע ואינו פותח דף, ולכן ההרשאה לא משנה לו.
    final hasSessionAction = startup.searchFieldActions.any(
      (item) =>
          item['mode'] != PluginSearchFieldActionMode.providerBooksFilter.name,
    );
    if (hasSessionAction &&
        !declaredPermissions.contains(pluginRunOnStartupPermission)) {
      warnings.add(
        '$field בלי ההרשאה "$pluginRunOnStartupPermission": לחיצה על הכפתור '
        'תפתח את דף התוסף במקום להעיר את מנוע הרקע',
      );
    }
  }

  static void _requireMinVersion(
    PluginManifest manifest,
    String minVersion,
    String feature,
    List<String> errors,
  ) {
    try {
      if (PluginVersionUtils.compareCoreVersions(
            minVersion,
            manifest.minAppVersion,
          ) >
          0) {
        errors.add(
          '$feature נתמך החל מגרסה $minVersion, אך minAppVersion שהוצהר הוא '
          '${manifest.minAppVersion}. עדכן את minAppVersion',
        );
      }
    } on PluginVersionFormatException {
      // minAppVersion נבדק ב-PluginManifestValidator.
    }
  }

  static void _validateLibraryBooks(
    PluginManifest manifest,
    PluginStartupContributions startup,
    Set<String> declaredPermissions,
    List<String> errors,
  ) {
    if (!declaredPermissions.contains(pluginLibraryBooksProvidePermission)) {
      errors.add(
        'contributes.startup.libraryBooks דורש את ההרשאה '
        '"$pluginLibraryBooksProvidePermission" ב-manifest',
      );
    }
    if (startup.libraryBooks.length >
        PluginLibraryBookProvider.maxItemsPerPlugin) {
      errors.add(
        'contributes.startup.libraryBooks מוגבל ל-'
        '${PluginLibraryBookProvider.maxItemsPerPlugin} ספקים',
      );
    }
    try {
      if (PluginVersionUtils.compareCoreVersions(
            _libraryBooksMinVersion,
            manifest.minAppVersion,
          ) >
          0) {
        errors.add(
          'contributes.startup.libraryBooks נתמך החל מגרסה '
          '$_libraryBooksMinVersion, אך minAppVersion שהוצהר הוא '
          '${manifest.minAppVersion}',
        );
      }
    } on PluginVersionFormatException {
      // minAppVersion נבדק ב-PluginManifestValidator.
    }
    final ids = <String>{};
    final providers = <String>{};
    for (final item in startup.libraryBooks) {
      try {
        final parsed = PluginLibraryBookProvider.parse(manifest.id, item);
        if (!ids.add(parsed.id)) {
          errors.add('contributes.startup.libraryBooks מכיל מזהה כפול');
        }
        if (!providers.add(parsed.provider)) {
          errors.add('contributes.startup.libraryBooks מכיל ספק כפול');
        }
        if (parsed.openAction case final action?) {
          DeclarativeSelectionAction.validateTemplate(
            action,
            declaredPermissions: declaredPermissions,
            source: DeclarativeClickSource.libraryBook,
          );
        }
      } on PluginLibraryBooksException catch (error) {
        errors.add('contributes.startup.libraryBooks לא תקין: $error');
      } on DeclarativeProgramException catch (error) {
        errors.add('contributes.startup.libraryBooks לא תקין: $error');
      }
    }
  }

  /// גרסת המינימום של מה שחדש מ-action בתפריט עצמו: הפעולה
  /// `localService.post` וההפניה `$storage`. ב-libraryBooks אין צורך: הם
  /// עצמם דורשים את אותה גרסה.
  static void _checkContextMenuActionVersions(
    PluginManifest manifest,
    List<Map<String, dynamic>> actions,
    List<String> errors,
  ) {
    final features = {
      if (actions.any((action) => action['type'] == 'localService.post'))
        'localService.post': _actionMinVersions['localService.post']!,
      if (actions.any(
        (action) => DeclarativeSelectionAction.storageKeys(action).isNotEmpty,
      ))
        r'ההפניה $storage': _storageReferenceMinVersion,
    };
    for (final MapEntry(key: feature, value: since) in features.entries) {
      try {
        if (PluginVersionUtils.compareCoreVersions(
              since,
              manifest.minAppVersion,
            ) >
            0) {
          errors.add(
            '$feature נתמכת החל מגרסה $since, אך minAppVersion שהוצהר הוא '
            '${manifest.minAppVersion}',
          );
        }
      } on PluginVersionFormatException {
        // minAppVersion נבדק ב-PluginManifestValidator.
      }
    }
  }

  /// פעולות host על פריטי תפריט הקשר: הצהרת הרשאה וגרסת מינימום. השגיאות
  /// המבניות נתפסות כבר ברישום דרך ContextMenuRegistry.
  static void _validateContextMenuActions(
    PluginManifest manifest,
    List<Map<String, dynamic>> items,
    Set<String> declaredPermissions,
    List<String> errors,
  ) {
    final actions = <Map<String, dynamic>>[];
    void collect(Map<String, dynamic> item) {
      if (item['action'] is Map) {
        actions.add(Map<String, dynamic>.from(item['action'] as Map));
      }
      final children = item['children'];
      if (children is List) {
        for (final child in children.whereType<Map>()) {
          collect(Map<String, dynamic>.from(child));
        }
      }
    }

    for (final item in items) {
      collect(item);
    }
    if (actions.isEmpty) return;

    try {
      if (PluginVersionUtils.compareCoreVersions(
            _contextMenuActionMinVersion,
            manifest.minAppVersion,
          ) >
          0) {
        errors.add(
          'action על פריט תפריט הקשר נתמך החל מגרסה '
          '$_contextMenuActionMinVersion, אך minAppVersion שהוצהר הוא '
          '${manifest.minAppVersion}',
        );
      }
    } on PluginVersionFormatException {
      // minAppVersion נבדק ב-PluginManifestValidator.
    }
    for (final action in actions) {
      try {
        DeclarativeSelectionAction.validateTemplate(
          action,
          declaredPermissions: declaredPermissions,
        );
      } on DeclarativeProgramException catch (error) {
        errors.add('contributes.startup.contextMenuItems לא תקין: $error');
      }
    }
    _checkContextMenuActionVersions(manifest, actions, errors);
  }

  /// ולידציית contributes.startup: סכימה (דרך אותם parsers של ה-runtime),
  /// הרשאות נדרשות וגרסת מינימום.
  static void _validateStartupContributions(
    PluginManifest manifest,
    Map<String, dynamic> manifestJson,
    Set<String> declaredPermissions,
    List<String> errors,
    List<String> warnings,
  ) {
    final contributes = manifestJson['contributes'];
    final startupRaw = contributes is Map ? contributes['startup'] : null;
    if (startupRaw == null) return;
    if (startupRaw is! Map) {
      errors.add('contributes.startup חייב להיות אובייקט');
      return;
    }
    final startupMap = Map<String, dynamic>.from(startupRaw);

    // בדיקות טיפוס על ה-JSON הגולמי: הפרסינג במודל סובלני (מדלג על ערכים
    // שגויים), ולכן טיפוס שגוי חייב להתגלות כאן ולא להיעלם בשקט.
    var hasTypeErrors = false;
    void checkListField(
      String field,
      bool Function(Object?) elementOk,
      String elementDescription,
    ) {
      final value = startupMap[field];
      if (value == null) return;
      if (value is! List) {
        errors.add('contributes.startup.$field חייב להיות מערך');
        hasTypeErrors = true;
        return;
      }
      if (value.any((element) => !elementOk(element))) {
        errors.add(
          'contributes.startup.$field מכיל ערך שאינו $elementDescription',
        );
        hasTypeErrors = true;
      }
    }

    checkListField('toolbarItems', (e) => e is Map, 'אובייקט');
    checkListField('contextMenuItems', (e) => e is Map, 'אובייקט');
    checkListField('publishedData', (e) => e is Map, 'אובייקט');
    checkListField('programs', (e) => e is Map, 'אובייקט');
    checkListField('searchDialogItems', (e) => e is Map, 'אובייקט');
    checkListField('searchFieldActions', (e) => e is Map, 'אובייקט');
    checkListField('externalEditions', (e) => e is Map, 'אובייקט');
    checkListField('libraryBooks', (e) => e is Map, 'אובייקט');
    checkListField(
      'activationEvents',
      (e) => e is String || (e is Map && e['topic'] is String),
      'מחרוזת או אובייקט עם topic',
    );
    final rawEvents = startupMap['activationEvents'];
    if (rawEvents is List) {
      for (final entry in rawEvents.whereType<Map>()) {
        final unknown = entry.keys.where(
          (key) => key != 'topic' && key != 'when',
        );
        if (unknown.isEmpty) continue;
        errors.add(
          'contributes.startup.activationEvents: שדה לא מוכר '
          '"${unknown.first}" (מותרים topic ו-when בלבד)',
        );
        hasTypeErrors = true;
      }
    }
    final keepAliveRaw = startupMap['keepAlive'];
    if (keepAliveRaw != null && keepAliveRaw is! bool) {
      errors.add('contributes.startup.keepAlive חייב להיות bool');
      hasTypeErrors = true;
    }
    if (hasTypeErrors) return;

    final startup = manifest.startup;
    if (startup == null) return;
    if (startup.keepAlive && !startup.hasInitialActivationTrigger) {
      errors.add(
        'contributes.startup.keepAlive דורש פקד או אירוע שמפעיל מנוע רקע',
      );
      return;
    }
    if (startup.isEmpty) {
      warnings.add('contributes.startup ריק — הסר אותו או הוסף תרומות');
      return;
    }

    if (!declaredPermissions.contains(pluginStartupContributionsPermission)) {
      errors.add(
        'contributes.startup דורש את ההרשאה '
        '"$pluginStartupContributionsPermission" ב-manifest',
      );
    }
    try {
      if (PluginVersionUtils.compareCoreVersions(
            _startupContributionsMinVersion,
            manifest.minAppVersion,
          ) >
          0) {
        errors.add(
          'contributes.startup נתמך החל מגרסה '
          '$_startupContributionsMinVersion, אך minAppVersion שהוצהר הוא '
          '${manifest.minAppVersion}. עדכן את minAppVersion',
        );
      }
    } on PluginVersionFormatException {
      // minAppVersion לא חוקי — נתפס ב-PluginManifestValidator.
    }

    _validateWhenConditions(manifest, startup, startupMap, errors);

    if (startup.toolbarItems.isNotEmpty) {
      final hasDeclarativeItems = startup.toolbarItems.any(
        DeclarativeToolbarTemplateCompiler.isDeclarative,
      );
      if (!declaredPermissions.contains('reader.toolbar')) {
        final message =
            'contributes.startup.toolbarItems דורש את ההרשאה "reader.toolbar" '
            'שלא הוכרזה ב-manifest';
        if (hasDeclarativeItems) {
          errors.add(message);
        } else {
          warnings.add(message);
        }
      }
      if (startup.toolbarItems.length >
          PluginToolbarRegistry.maxTopLevelItemsPerPlugin) {
        errors.add(
          'contributes.startup.toolbarItems מוגבל ל-'
          '${PluginToolbarRegistry.maxTopLevelItemsPerPlugin} פריטים',
        );
      }
      final toolbarIds = startup.toolbarItems
          .map((item) => item['id'])
          .whereType<String>()
          .toList();
      if (toolbarIds.toSet().length != toolbarIds.length) {
        errors.add('contributes.startup.toolbarItems מכיל מזהה כפול');
      }
      _validateNewTabItems(
        manifest,
        'toolbarItems',
        startup.toolbarItems,
        errors,
      );
      _validateBookFilters(
        manifest,
        'toolbarItems',
        startup.toolbarItems,
        errors,
        warnings,
      );
      final registry = PluginToolbarRegistry.detached();
      for (final item in startup.toolbarItems.where(
        (item) => !DeclarativeToolbarTemplateCompiler.isDeclarative(item),
      )) {
        try {
          registry.registerPayload(manifest.id, item);
        } catch (e) {
          errors.add('contributes.startup.toolbarItems לא תקין: $e');
        }
      }
    }

    if (startup.contextMenuItems.isNotEmpty) {
      if (!declaredPermissions.contains('reader.context_menu')) {
        warnings.add(
          'contributes.startup.contextMenuItems דורש את ההרשאה '
          '"reader.context_menu" שלא הוכרזה ב-manifest',
        );
      }
      _validateNewTabItems(
        manifest,
        'contextMenuItems',
        startup.contextMenuItems,
        errors,
      );
      _validateBookFilters(
        manifest,
        'contextMenuItems',
        startup.contextMenuItems,
        errors,
        warnings,
      );
      final registry = ContextMenuRegistry.detached();
      for (final item in startup.contextMenuItems) {
        try {
          registry.registerPayload(manifest.id, item);
        } catch (e) {
          errors.add('contributes.startup.contextMenuItems לא תקין: $e');
        }
      }
      _validateContextMenuActions(
        manifest,
        startup.contextMenuItems,
        declaredPermissions,
        errors,
      );
    }

    if (startup.publishedData.isNotEmpty) {
      if (!declaredPermissions.contains('published_data.write')) {
        warnings.add(
          'contributes.startup.publishedData דורש את ההרשאה '
          '"published_data.write" שלא הוכרזה ב-manifest',
        );
      }
      for (final record in startup.publishedData) {
        final type = record['type'];
        final key = record['key'];
        final scope = record['scope'];
        if (type is! String ||
            type.isEmpty ||
            key is! String ||
            key.isEmpty ||
            record['payload'] == null ||
            (scope != null && scope is! String)) {
          errors.add(
            'רשומת contributes.startup.publishedData חייבת לכלול type, key '
            'ו-payload (ו-scope מחרוזת אם צוין): ${jsonEncode(record)}',
          );
        }
      }
    }

    if (startup.searchDialogItems.isNotEmpty) {
      if (!declaredPermissions.contains('search.dialog')) {
        errors.add(
          'contributes.startup.searchDialogItems דורש את ההרשאה '
          '"search.dialog" שלא הוכרזה ב-manifest',
        );
      }
      if (startup.searchDialogItems.length >
          PluginSearchDialogItem.maxItemsPerPlugin) {
        errors.add(
          'contributes.startup.searchDialogItems מוגבל ל-'
          '${PluginSearchDialogItem.maxItemsPerPlugin} פריטים',
        );
      }
      if (startup.searchDialogItems.any(
        (item) => item['openPluginOnSubmit'] == true,
      )) {
        try {
          if (PluginVersionUtils.compareCoreVersions(
                _searchSubmitRoutingMinVersion,
                manifest.minAppVersion,
              ) >
              0) {
            errors.add(
              'openPluginOnSubmit נתמך החל מגרסה '
              '$_searchSubmitRoutingMinVersion, אך minAppVersion שהוצהר הוא '
              '${manifest.minAppVersion}. עדכן את minAppVersion',
            );
          }
        } on PluginVersionFormatException {
          // minAppVersion נבדק ב-PluginManifestValidator.
        }
      }
      if (startup.searchDialogItems.any(
        (item) => item['resultsAction'] != null,
      )) {
        try {
          if (PluginVersionUtils.compareCoreVersions(
                _searchResultsActionMinVersion,
                manifest.minAppVersion,
              ) >
              0) {
            errors.add(
              'resultsAction נתמך החל מגרסה '
              '$_searchResultsActionMinVersion, אך minAppVersion שהוצהר הוא '
              '${manifest.minAppVersion}. עדכן את minAppVersion',
            );
          }
        } on PluginVersionFormatException {
          // minAppVersion נבדק ב-PluginManifestValidator.
        }
      }
      if (startup.searchDialogItems.any(
        (item) => item.containsKey('resultsActionIcon'),
      )) {
        _requireMinVersion(
          manifest,
          _searchResultsActionIconMinVersion,
          'searchDialogItems: resultsActionIcon',
          errors,
        );
      }
      if (startup.searchDialogItems.any(
        (item) => item['type'] == 'switch' || item.containsKey('persist'),
      )) {
        _requireMinVersion(
          manifest,
          _searchUiOptionsMinVersion,
          'searchDialogItems: type "switch" ו-persist',
          errors,
        );
      }
      _validateBookFilters(
        manifest,
        'searchDialogItems',
        startup.searchDialogItems,
        errors,
        warnings,
        keysRequireVersion: true,
      );
      final itemIds = <String>{};
      for (final item in startup.searchDialogItems) {
        try {
          final parsed = PluginSearchDialogItem.fromPayload(item);
          if (!itemIds.add(parsed.id)) {
            errors.add('contributes.startup.searchDialogItems מכיל מזהה כפול');
          }
          final icon = parsed.resultsActionIcon;
          if (icon != null && pluginIconFromName(icon) == null) {
            warnings.add(
              'contributes.startup.searchDialogItems: האייקון "$icon" אינו '
              'מוכר',
            );
          }
        } on PluginSearchDialogItemException catch (error) {
          errors.add('contributes.startup.searchDialogItems לא תקין: $error');
        }
      }
    }

    if (startup.searchFieldActions.isNotEmpty) {
      _validateSearchFieldActions(
        manifest,
        startup,
        declaredPermissions,
        errors,
        warnings,
      );
    }

    if (startup.externalEditions.isNotEmpty) {
      for (final permission in const ['database.read', 'library.books.read']) {
        if (!declaredPermissions.contains(permission)) {
          errors.add(
            'contributes.startup.externalEditions דורש את ההרשאה '
            '"$permission" ב-manifest',
          );
        }
      }
      if (startup.externalEditions.length >
          PluginExternalEditionsRegistry.maxItemsPerPlugin) {
        errors.add(
          'contributes.startup.externalEditions מוגבל ל-'
          '${PluginExternalEditionsRegistry.maxItemsPerPlugin} תרומות',
        );
      }
      try {
        if (PluginVersionUtils.compareCoreVersions(
              _externalEditionsMinVersion,
              manifest.minAppVersion,
            ) >
            0) {
          errors.add(
            'contributes.startup.externalEditions נתמך החל מגרסה '
            '$_externalEditionsMinVersion, אך minAppVersion שהוצהר הוא '
            '${manifest.minAppVersion}',
          );
        }
      } on PluginVersionFormatException {
        // minAppVersion נבדק ב-PluginManifestValidator.
      }
      final declaredSourceIds = {
        for (final source in manifest.databaseSources)
          if (source['id'] is String) source['id'] as String,
      };
      final editionIds = <String>{};
      for (final item in startup.externalEditions) {
        try {
          final parsed = PluginExternalEditionsRegistry.parsePayload(
            item,
            declaredSourceIds: declaredSourceIds,
          );
          if (!editionIds.add(parsed.id)) {
            errors.add('contributes.startup.externalEditions מכיל מזהה כפול');
          }
        } on PluginExternalEditionsException catch (error) {
          errors.add('contributes.startup.externalEditions לא תקין: $error');
        }
      }
    }

    if (startup.libraryBooks.isNotEmpty) {
      _validateLibraryBooks(manifest, startup, declaredPermissions, errors);
    }

    final compiledPrograms = <String, CompiledDeclarativeProgram>{};
    if (startup.programs.isNotEmpty) {
      if (startup.programs.length > 8) {
        errors.add('contributes.startup.programs מוגבל ל-8 תכניות');
      }
      try {
        if (PluginVersionUtils.compareCoreVersions(
              _declarativeProgramsMinVersion,
              manifest.minAppVersion,
            ) >
            0) {
          errors.add(
            'contributes.startup.programs נתמך החל מגרסה '
            '$_declarativeProgramsMinVersion, אך minAppVersion שהוצהר הוא '
            '${manifest.minAppVersion}',
          );
        }
      } on PluginVersionFormatException {
        // minAppVersion נבדק ב-PluginManifestValidator.
      }
      final usedCommandTypes = <String>{
        for (final program in startup.programs)
          if (program['commands'] case final List commands)
            for (final command in commands.whereType<Map>())
              if (command['type'] case final String type) type,
      };
      for (final entry in _commandMinVersions.entries) {
        if (!usedCommandTypes.contains(entry.key)) continue;
        try {
          if (PluginVersionUtils.compareCoreVersions(
                entry.value,
                manifest.minAppVersion,
              ) >
              0) {
            errors.add(
              '${entry.key} נתמכת החל מגרסה ${entry.value}, אך '
              'minAppVersion שהוצהר הוא ${manifest.minAppVersion}',
            );
          }
        } on PluginVersionFormatException {
          // minAppVersion נבדק ב-PluginManifestValidator.
        }
      }
      final sourceIds = {
        for (final source in manifest.databaseSources)
          if (source['id'] is String) source['id'] as String,
      };
      final compiler = DeclarativeProgramCompiler(
        declaredPermissions: declaredPermissions,
        declaredSourceIds: sourceIds,
      );
      final programIds = <String>{};
      for (final program in startup.programs) {
        try {
          final compiled = compiler.compile(program);
          if (!programIds.add(compiled.id)) {
            errors.add(
              'contributes.startup.programs מכיל מזהה כפול: ${compiled.id}',
            );
          } else {
            compiledPrograms[compiled.id] = compiled;
          }
        } on DeclarativeProgramException catch (error) {
          errors.add('contributes.startup.programs לא תקין: $error');
        }
      }
    }

    final declarativeToolbarItems = startup.toolbarItems
        .where(DeclarativeToolbarTemplateCompiler.isDeclarative)
        .toList();
    if (declarativeToolbarItems.isNotEmpty) {
      if (declarativeToolbarItems.any(
        (item) => item.containsKey('openPlugin'),
      )) {
        try {
          if (PluginVersionUtils.compareCoreVersions(
                _boundToolbarOpenPluginMinVersion,
                manifest.minAppVersion,
              ) >
              0) {
            errors.add(
              'openPlugin בפקד קשור נתמך החל מגרסה '
              '$_boundToolbarOpenPluginMinVersion, אך minAppVersion שהוצהר הוא '
              '${manifest.minAppVersion}. עדכן את minAppVersion',
            );
          }
        } on PluginVersionFormatException {
          // minAppVersion נבדק ב-PluginManifestValidator.
        }
      }
      final usedActionTypes = <String>{
        for (final item in declarativeToolbarItems) ...[
          if (item['action'] case {'type': final String type}) type,
          if (item['childrenBinding'] case {
            'itemTemplate': {'action': {'type': final String type}},
          })
            type,
        ],
      };
      for (final entry in _actionMinVersions.entries) {
        if (!usedActionTypes.contains(entry.key)) continue;
        try {
          if (PluginVersionUtils.compareCoreVersions(
                entry.value,
                manifest.minAppVersion,
              ) >
              0) {
            errors.add(
              '${entry.key} נתמכת החל מגרסה ${entry.value}, אך '
              'minAppVersion שהוצהר הוא ${manifest.minAppVersion}',
            );
          }
        } on PluginVersionFormatException {
          // minAppVersion נבדק ב-PluginManifestValidator.
        }
      }
      try {
        DeclarativeToolbarTemplateCompiler(
          declaredPermissions: declaredPermissions,
          programs: compiledPrograms,
        ).compileAll(manifest.id, declarativeToolbarItems);
      } on DeclarativeProgramException catch (error) {
        errors.add('contributes.startup.toolbarItems לא תקין: $error');
      } on PluginToolbarException catch (error) {
        errors.add('contributes.startup.toolbarItems לא תקין: $error');
      }
    }

    if (startup.activationEvents.isNotEmpty &&
        !declaredPermissions.contains(pluginRunOnStartupPermission)) {
      warnings.add(
        'contributes.startup.activationEvents מדליק את מנוע התוסף בלי כניסה '
        'לדף שלו, ולכן דורש גם את ההרשאה "$pluginRunOnStartupPermission" '
        'שלא הוכרזה ב-manifest',
      );
    }
    if (startup.keepAlive) {
      if (!declaredPermissions.contains(pluginRunOnStartupPermission)) {
        errors.add(
          'contributes.startup.keepAlive דורש את ההרשאה '
          '"$pluginRunOnStartupPermission"',
        );
      }
      if (!declaredPermissions.contains(pluginBackgroundKeepAlivePermission)) {
        errors.add(
          'contributes.startup.keepAlive דורש את ההרשאה '
          '"$pluginBackgroundKeepAlivePermission"',
        );
      }
    } else if (declaredPermissions.contains(
      pluginBackgroundKeepAlivePermission,
    )) {
      warnings.add(
        'ההרשאה "$pluginBackgroundKeepAlivePermission" הוצהרה ללא '
        'contributes.startup.keepAlive: true',
      );
    }
    for (final topic in startup.activationEvents) {
      if (topic == PluginStartupContributions.startupActivationTopic) continue;
      if (!_knownEvents.contains(topic)) {
        warnings.add(
          'contributes.startup.activationEvents — נושא לא מוכר: $topic',
        );
        continue;
      }
      final permission = 'events.subscribe:$topic';
      if (pluginValidPermissions.contains(permission) &&
          !declaredPermissions.contains(permission)) {
        warnings.add(
          'activation event "$topic" דורש את ההרשאה "$permission" '
          'שלא הוכרזה ב-manifest',
        );
      }
    }
  }

  /// בדיקות network — כל הליקויים כאן מסווגים כ-warnings, כי לפי התיעוד
  /// הרשמי `network.allowlist` הוא "שדה הצהרתי בלבד" (ברירת מחדל `[]`)
  /// וההרשאה בפועל מנוהלת ע"י אוצריא בקוד. אריזה לא תיחסם, אך נציין למפתח
  /// שאם הוא מצהיר על שימוש ברשת — כדאי להצהיר במפורש לאן.
  ///
  /// החריג הוא תוסף שדורש [pluginStrictNetworkPermissionsVersion] ומעלה:
  /// שם `network.localhost` ו-`network.access` נפרדות לחלוטין, ויעד בלי ההרשאה
  /// שלו ייחסם בכל מקרה — לכן חוסר התאמה בין ה-allowlist להרשאות הוא שגיאה.
  static void _validateNetwork(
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

  /// זהות `contributes.toolTab.title` ל-name נאכפת כשגיאה חוסמת ב-
  /// `PluginManifestValidator.validateManifest` (רץ גם בהתקנה וגם באריזה),
  /// לכן אין כאן בדיקה נוספת. נשמר כ-hook עתידי לאזהרות עיצוב סביב הטאב.
  static void _checkNameVsToolTabTitle(
    Map<String, dynamic> manifestJson,
    List<String> warnings,
  ) {
    return;
  }

  // ===== File collection =====

  /// אוסף קבצים נסרקים: manifest.json + קוד (js/mjs/cjs/html/vue/svelte) + סגנון (css/html).
  static Map<String, File> _collectScannableFiles(String directoryPath) {
    final out = <String, File>{};
    final dir = Directory(directoryPath);
    if (!dir.existsSync()) return out;
    for (final entity in dir.listSync(recursive: true)) {
      if (entity is! File) continue;
      final rel = p.relative(entity.path, from: directoryPath);
      // נורמליזציה ל-forward slashes כמו ב-zip entries
      final relNorm = rel.replaceAll('\\', '/');
      if (relNorm == 'manifest.json' ||
          _isCodeLikeFile(relNorm) ||
          _isStyleLikeFile(relNorm)) {
        out[relNorm] = entity;
      }
    }
    return out;
  }

  static final RegExp _codeFileRe = RegExp(
    r'\.(?:js|mjs|cjs|html?|vue|svelte)$',
    caseSensitive: false,
  );
  static final RegExp _styleFileRe = RegExp(
    r'\.(?:css|html?)$',
    caseSensitive: false,
  );

  static bool _isCodeLikeFile(String name) => _codeFileRe.hasMatch(name);
  static bool _isStyleLikeFile(String name) => _styleFileRe.hasMatch(name);

  // ===== Code scanning =====

  static final RegExp _callRe = RegExp(
    r'''Otzaria\s*\.\s*call\s*\(\s*['"]([a-zA-Z][\w.]*)['"]''',
  );
  static final RegExp _onRe = RegExp(
    r'''Otzaria\s*\.\s*on\s*\(\s*['"]([a-zA-Z][\w.]*)['"]''',
  );
  static final RegExp _offRe = RegExp(
    r'''Otzaria\s*\.\s*off\s*\(\s*['"]([a-zA-Z][\w.]*)['"]''',
  );
  static final RegExp _shorthandRe = RegExp(
    r'''Otzaria\s*\.\s*([a-z][a-zA-Z0-9_]*)\s*\.\s*([a-zA-Z][a-zA-Z0-9_]*)\s*\(''',
  );

  static _ApiUsage _scanCodeForApiUsage(String text) {
    final cleaned = _stripCommentsForScan(text);
    final methods = <String>{};
    final events = <String>{};

    for (final m in _callRe.allMatches(cleaned)) {
      methods.add(m.group(1)!);
    }
    for (final m in _shorthandRe.allMatches(cleaned)) {
      final holder = m.group(1)!;
      final method = m.group(2)!;
      if (_reservedHolderFields.contains(holder)) continue;
      methods.add('$holder.$method');
    }
    for (final m in _onRe.allMatches(cleaned)) {
      events.add(m.group(1)!);
    }
    for (final m in _offRe.allMatches(cleaned)) {
      events.add(m.group(1)!);
    }
    return _ApiUsage(methods: methods, events: events);
  }

  @visibleForTesting
  static String stripCommentsForScan(String text, {bool html = false}) =>
      _stripCommentsForScan(html ? _withoutHtmlComments(text) : text);

  static final RegExp _markupFileRe = RegExp(
    r'\.(?:html?|vue|svelte)$',
    caseSensitive: false,
  );

  /// בטקסט HTML גרשיים (רמב"ם) אינם מחרוזת JS, ולכן הערות HTML מוסרות לפני
  /// הסריקה, שאחרת הייתה רואה את ההערה כחלק ממחרוזת.
  static String _withoutHtmlComments(String text) {
    final out = StringBuffer();
    var from = 0;
    while (true) {
      final open = text.indexOf('<!--', from);
      final close = open < 0 ? -1 : text.indexOf('-->', open + 4);
      if (close < 0) break;
      out.write(text.substring(from, open));
      from = close + 3;
    }
    out.write(text.substring(from));
    return out.toString();
  }

  static const int _slash = 0x2F; // /
  static const int _star = 0x2A; // *
  static const int _backslash = 0x5C; // \
  static const int _lineFeed = 0x0A;
  static const int _carriageReturn = 0x0D;

  /// `/` אחרי אחד מאלה פותח regex literal ולא חלוקה. `]` לא ברשימה: `e[t]/2`.
  static final Set<int> _regexContextChars = r'=(,;:!?~&|+-*/%<>{}['.codeUnits
      .toSet();

  static const int _regexLookaheadLimit = 4096;
  static const Set<String> _regexContextKeywords = {
    'return',
    'throw',
    'in',
    'of',
    'typeof',
    'delete',
    'void',
    'instanceof',
    'new',
  };

  /// מסיר הערות ו-regex literals ומשאיר מחרוזות. לולאה ולא ריגקס: ריגקס על קובץ
  /// של מגה-בתים לא מגיע ל-safepoint ועוצר את ה-GC של כל ה-isolates, כולל ה-UI.
  static String _stripCommentsForScan(String text) {
    final n = text.length;
    final out = StringBuffer();
    var copyFrom = 0;
    void drop(int start, int end) {
      out.write(text.substring(copyFrom, start));
      copyFrom = end;
    }

    final longLineRegexEnds = <int, int>{};

    // מצב התו המשמעותי האחרון, לזיהוי regex מול חלוקה.
    var regexAllowed = true;
    var lastSignificant = -1;
    var wordStart = -1;
    // אחרי חיפוש כושל אין סוגר בהמשך, וחיפוש חוזר היה ריבועי.
    var noBlockEnd = false;
    var noHtmlEnd = false;
    final unterminatedQuotes = <int>{};

    var i = 0;
    while (i < n) {
      final c = text.codeUnitAt(i);
      final next = i + 1 < n ? text.codeUnitAt(i + 1) : -1;

      if (c == _slash && next == _slash) {
        var end = i + 2;
        while (end < n && !_isLineBreak(text.codeUnitAt(end))) {
          end++;
        }
        drop(i, end);
        i = end;
        continue;
      }
      if (c == _slash && next == _star && !noBlockEnd) {
        final close = text.indexOf('*/', i + 2);
        if (close >= 0) {
          drop(i, close + 2);
          i = close + 2;
          continue;
        }
        noBlockEnd = true;
      }
      if (c == 0x3C && !noHtmlEnd && text.startsWith('<!--', i)) {
        final close = text.indexOf('-->', i + 4);
        if (close >= 0) {
          drop(i, close + 3);
          i = close + 3;
          continue;
        }
        noHtmlEnd = true;
      }
      if ((c == 0x27 || c == 0x22 || c == 0x60) &&
          !unterminatedQuotes.contains(c)) {
        final end = _stringLiteralEnd(text, i);
        if (end > 0) {
          lastSignificant = end - 1;
          regexAllowed = false;
          wordStart = -1;
          i = end;
          continue;
        }
        unterminatedQuotes.add(c);
      }
      if (c == _slash &&
          (regexAllowed ||
              _endsWithRegexKeyword(text, wordStart, lastSignificant))) {
        final end = _regexLiteralEnd(text, i, longLineRegexEnds);
        if (end > 0) {
          drop(i, end);
          out.write(' ');
          lastSignificant = end - 1;
          regexAllowed = false;
          wordStart = -1;
          i = end;
          continue;
        }
      }

      if (!_isWhitespace(c)) {
        if (_isWordChar(c)) {
          if (wordStart < 0 || lastSignificant != i - 1) wordStart = i;
          regexAllowed = false;
        } else {
          wordStart = -1;
          // `i++ / 2` הוא חלוקה, אבל ב־`i+++ /x/` הפלוס השלישי פותח ביטוי.
          final isIncrement =
              (c == 0x2B || c == 0x2D) &&
              regexAllowed &&
              i > 0 &&
              lastSignificant == i - 1 &&
              text.codeUnitAt(i - 1) == c;
          regexAllowed = _regexContextChars.contains(c) && !isIncrement;
        }
        lastSignificant = i;
      }
      i++;
    }
    out.write(text.substring(copyFrom));
    return out.toString();
  }

  /// המיקום שאחרי המרכאה הסוגרת, או -1 אם המחרוזת לא נסגרת עד סוף הטקסט.
  static int _stringLiteralEnd(String text, int start) {
    final quote = text.codeUnitAt(start);
    var i = start + 1;
    while (i < text.length) {
      final c = text.codeUnitAt(i);
      if (c == _backslash) {
        i += 2;
      } else if (c == quote) {
        return i + 1;
      } else {
        i++;
      }
    }
    return -1;
  }

  /// המיקום שאחרי ה-flags של regex literal שמתחיל ב-[start], או -1 אם
  /// אין `/` סוגר באותה שורה. ב-character class מותר `/` לא בורח.
  static int _regexLiteralEnd(
    String text,
    int start,
    Map<int, int> longLineEnds,
  ) {
    if (longLineEnds.isNotEmpty) {
      final cached = longLineEnds[start];
      if (cached != null) return _afterRegexFlags(text, cached);
    }
    final n = text.length;
    var i = start + 1;
    var inClass = false;
    final limit = start + _regexLookaheadLimit;
    while (i < n) {
      final c = text.codeUnitAt(i);
      if (_isLineBreak(c)) return -1;
      if (i > limit) {
        _cacheLongLineRegexEnds(text, start, i, longLineEnds);
        return _afterRegexFlags(text, longLineEnds[start]!);
      }
      if (c == _backslash) {
        if (i + 1 >= n || _isLineBreak(text.codeUnitAt(i + 1))) return -1;
        i += 2;
        continue;
      }
      if (inClass) {
        if (c == 0x5D) inClass = false; // ]
      } else if (c == 0x5B) {
        inClass = true; // [
      } else if (c == _slash) {
        if (i == start + 1) return -1;
        return _afterRegexFlags(text, i + 1);
      }
      i++;
    }
    return -1;
  }

  static int _afterRegexFlags(String text, int end) {
    if (end < 0) return -1;
    while (end < text.length && 'dgimsuvy'.contains(text[end])) {
      end++;
    }
    return end;
  }

  // מעבר לאחור מחשב את הסוגר מכל לוכסן לפי המצב בתוך ומחוץ למחלקת תווים.
  // כך ניסיונות נוספים באותה שורה אינם חוזרים על החיפוש הארוך.
  static void _cacheLongLineRegexEnds(
    String text,
    int start,
    int lineEnd,
    Map<int, int> ends,
  ) {
    ends.clear();
    while (lineEnd < text.length && !_isLineBreak(text.codeUnitAt(lineEnd))) {
      lineEnd++;
    }
    var patternEnd = -1;
    var classEnd = -1;
    var afterEscape = (patternEnd, classEnd);
    for (var i = lineEnd - 1; i >= start; i--) {
      final c = text.codeUnitAt(i);
      if (c == _slash) ends[i] = patternEnd;
      final next = (patternEnd, classEnd);
      (patternEnd, classEnd) = switch (c) {
        _backslash => afterEscape,
        _slash => (i + 1, classEnd),
        0x5B => (classEnd, classEnd),
        0x5D => (patternEnd, patternEnd),
        _ => next,
      };
      afterEscape = next;
    }
  }

  static bool _endsWithRegexKeyword(String text, int wordStart, int wordEnd) {
    if (wordStart < 0 || wordEnd - wordStart >= 10) return false;
    return _regexContextKeywords.contains(
      text.substring(wordStart, wordEnd + 1),
    );
  }

  static bool _isLineBreak(int c) => c == _lineFeed || c == _carriageReturn;

  static bool _isWhitespace(int c) =>
      c == 0x20 ||
      c == 0x09 ||
      c == 0x0B ||
      c == 0x0C ||
      _isLineBreak(c) ||
      c == 0xA0 ||
      c == 0x1680 ||
      (c >= 0x2000 && c <= 0x200A) ||
      c == 0x2028 ||
      c == 0x2029 ||
      c == 0x202F ||
      c == 0x205F ||
      c == 0x3000 ||
      c == 0xFEFF;

  static bool _isWordChar(int c) =>
      (c >= 0x30 && c <= 0x39) ||
      (c >= 0x41 && c <= 0x5A) ||
      (c >= 0x61 && c <= 0x7A) ||
      c == 0x5F;

  // ===== Design compliance =====

  static final RegExp _namedColorRe = RegExp(
    r'\b(black|white|red|green|blue|yellow|gray|grey|purple|orange|pink|brown|cyan|magenta|silver|gold|maroon|navy|teal|olive|aqua|fuchsia|lime|violet|indigo|coral|crimson|salmon|khaki|beige|ivory|wheat|tan|chocolate|tomato|turquoise|orchid)\b',
    caseSensitive: false,
  );
  static final RegExp _hexColorRe = RegExp(r'#[0-9a-fA-F]{3,8}\b');
  static final RegExp _rgbHslRe = RegExp(
    r'\b(?:rgb|rgba|hsl|hsla)\s*\(',
    caseSensitive: false,
  );
  static final RegExp _colorPropRe = RegExp(
    r'(?:^|[\s;{])(color|background(?:-color)?|border(?:-(?:top|right|bottom|left))?(?:-color)?|outline(?:-color)?|fill|stroke)\s*:\s*([^;}]+)',
    caseSensitive: false,
  );

  static DesignComplianceReport _checkDesignCompliance(
    Map<String, File> files,
  ) {
    final violations = <String>[];
    final cssChunks = <_CssChunk>[];
    var sawAnyHtml = false;
    var sawAnyCss = false;

    for (final entry in files.entries) {
      final name = entry.key;
      final file = entry.value;

      if (RegExp(r'\.css$', caseSensitive: false).hasMatch(name)) {
        sawAnyCss = true;
        try {
          cssChunks.add(_CssChunk(name, file.readAsStringSync()));
        } catch (_) {}
      } else if (RegExp(r'\.html?$', caseSensitive: false).hasMatch(name)) {
        sawAnyHtml = true;
        String html;
        try {
          html = file.readAsStringSync();
        } catch (_) {
          continue;
        }

        final rootMatch = RegExp(
          r'<html\b([^>]*)>',
          caseSensitive: false,
        ).firstMatch(html);
        if (rootMatch != null) {
          final attrs = rootMatch.group(1) ?? '';
          if (!RegExp(
            r'''\bdir\s*=\s*['"]\s*rtl\s*['"]''',
            caseSensitive: false,
          ).hasMatch(attrs)) {
            violations.add('$name: תג <html> חייב לכלול dir="rtl"');
          }
          if (!RegExp(
            r'''\blang\s*=\s*['"]\s*he\s*['"]''',
            caseSensitive: false,
          ).hasMatch(attrs)) {
            violations.add('$name: תג <html> חייב לכלול lang="he"');
          }
        }

        final styleRe = RegExp(
          r'<style[^>]*>([\s\S]*?)</style>',
          caseSensitive: false,
        );
        for (final m in styleRe.allMatches(html)) {
          cssChunks.add(_CssChunk('$name (<style>)', m.group(1) ?? ''));
        }
      }
    }

    if (!sawAnyHtml && !sawAnyCss) {
      return const DesignComplianceReport(
        compliant: false,
        violations: [
          'לא נמצאו קבצי HTML/CSS שניתן לבדוק את תאימות העיצוב שלהם',
        ],
      );
    }

    for (final chunk in cssChunks) {
      var stripped = _stripSkippedAtRules(_stripCssComments(chunk.css));
      // הגדרות של CSS custom properties (`--color-foo: #xxx;`,
      // `--font-size-base: 18px;`, וכד') מותרות במפורש לפי DESIGN_GUIDE —
      // הן ברירות מחדל לפני applyTheme. מוציאים אותן מהמחרוזת לפני סריקה
      // כדי שלא יזוהו כהפרה.
      stripped = stripped.replaceAll(
        RegExp(r'--[a-zA-Z_][\w-]*\s*:\s*[^;}]+;?'),
        '',
      );
      final seen = <String>{};
      void addOnce(String type, String message) {
        if (!seen.add(type)) return;
        violations.add(message);
      }

      // 1. צבעי hex
      final hexMatches = _hexColorRe
          .allMatches(stripped)
          .map((m) => m.group(0)!)
          .toList();
      if (hexMatches.isNotEmpty) {
        final sample = hexMatches.toSet().take(3).join(', ');
        addOnce(
          'hex',
          '${chunk.name}: צבעי hex מקודדים ($sample). חובה var(--color-*)',
        );
      }

      // 2. rgb/hsl
      if (_rgbHslRe.hasMatch(stripped)) {
        addOnce(
          'rgb',
          '${chunk.name}: ערכי rgb()/rgba()/hsl()/hsla() מקודדים. חובה var(--color-*)',
        );
      }

      // 3. שמות צבעים באנגלית בערכי color/background/border/outline/fill/stroke
      for (final propMatch in _colorPropRe.allMatches(stripped)) {
        final value = (propMatch.group(2) ?? '').trim();
        if (RegExp(r'var\s*\(').hasMatch(value)) continue;
        final firstToken = value.split(RegExp(r'[\s,]'))[0].toLowerCase();
        if (pluginDesignColorKeywords.contains(firstToken)) continue;
        if (RegExp(r'^[\d.]+(px|em|rem|%)?$').hasMatch(firstToken)) continue;
        if (_namedColorRe.hasMatch(value)) {
          final preview = value.length > 40 ? value.substring(0, 40) : value;
          addOnce(
            'named',
            '${chunk.name}: שם צבע באנגלית בערך CSS ("$preview"). חובה var(--color-*)',
          );
          break;
        }
      }

      // 4. font-family שאינו var(--font-*) ואינו מילת מפתח מותרת
      for (final m in RegExp(
        r'font-family\s*:\s*([^;}]+)',
        caseSensitive: false,
      ).allMatches(stripped)) {
        final value = (m.group(1) ?? '').trim();
        if (RegExp(
          r'var\s*\(\s*--font',
          caseSensitive: false,
        ).hasMatch(value)) {
          continue;
        }
        if (pluginDesignFontFamilyKeywords.contains(value.toLowerCase())) {
          continue;
        }
        final preview = value.length > 50 ? value.substring(0, 50) : value;
        addOnce(
          'font-family',
          '${chunk.name}: font-family מקודד ("$preview"). '
              '$pluginDesignFontFamilyHint',
        );
        break;
      }

      // 5. font-size ב-px קבוע
      for (final m in RegExp(
        r'font-size\s*:\s*([^;}]+)',
        caseSensitive: false,
      ).allMatches(stripped)) {
        final value = (m.group(1) ?? '').trim();
        if (RegExp(r'var\s*\(').hasMatch(value)) continue;
        if (RegExp(
          r'^\d+(?:\.\d+)?\s*(?:em|rem|%)$',
          caseSensitive: false,
        ).hasMatch(value)) {
          continue;
        }
        if (RegExp(r'^0(?:px)?$').hasMatch(value)) continue;
        // חריג פס הכותרת: DESIGN_GUIDE מחייב שם גדלים קשיחים ב-px דווקא, כדי
        // שהפס לא יתנפח עם גופן הקריאה של המשתמש. נאכף לפי שם הסלקטור.
        if (_isTopBarSelector(_selectorAtOffset(stripped, m.start))) continue;
        if (RegExp(r'\d+\s*px', caseSensitive: false).hasMatch(value)) {
          final preview = value.length > 30 ? value.substring(0, 30) : value;
          addOnce(
            'font-size-px',
            '${chunk.name}: font-size ב-px קבוע ("$preview"). '
                '$pluginDesignFontSizeHint',
          );
          break;
        }
      }

      // 6. border-radius ב-px ארביטררי
      for (final m in RegExp(
        r'border-radius\s*:\s*([^;}]+)',
        caseSensitive: false,
      ).allMatches(stripped)) {
        final value = (m.group(1) ?? '').trim();
        if (RegExp(r'var\s*\(').hasMatch(value)) continue;
        if (RegExp(r'^0(?:px)?(?:\s+0(?:px)?)*$').hasMatch(value)) continue;
        if (RegExp(r'^\d+(?:\.\d+)?\s*%$').hasMatch(value)) continue;
        if (RegExp(r'\d+\s*px', caseSensitive: false).hasMatch(value)) {
          final preview = value.length > 30 ? value.substring(0, 30) : value;
          addOnce(
            'radius-px',
            '${chunk.name}: border-radius ב-px קבוע ("$preview"). '
                '$pluginDesignRadiusHint',
          );
          break;
        }
      }
    }

    // נדרש שימוש כלשהו ב-var(--color-*)
    final usesColorVar = cssChunks.any(
      (c) =>
          RegExp(r'var\s*\(\s*--color-', caseSensitive: false).hasMatch(c.css),
    );
    if (cssChunks.isNotEmpty && !usesColorVar) {
      violations.add(
        'לא נמצא שימוש כלשהו ב-var(--color-*) — חובה להזין צבעים מ-API לפי תיעוד העיצוב',
      );
    }

    return DesignComplianceReport(
      compliant: violations.isEmpty,
      violations: violations,
    );
  }

  static String _selectorAtOffset(String css, int index) {
    final open = css.lastIndexOf('{', index);
    if (open <= 0) return '';
    final start = [
      css.lastIndexOf('}', open - 1),
      css.lastIndexOf('{', open - 1),
    ].reduce((a, b) => a > b ? a : b);
    return css.substring(start + 1, open).trim();
  }

  /// פס כותרת התוסף — הסלקטור המוסכם ב-DESIGN_GUIDE (`.topbar` / `.top-bar`).
  static bool _isTopBarSelector(String selector) => RegExp(
    pluginDesignTopBarSelectorPattern,
    caseSensitive: false,
  ).hasMatch(selector);

  static String _stripCssComments(String css) =>
      css.replaceAll(RegExp(r'/\*[\s\S]*?\*/'), '');

  /// מוציא כללי @ שאינם נבדקים (`@font-face`: שם הגופן שם הוא ההגדרה עצמה).
  static String _stripSkippedAtRules(String css) => css.replaceAll(
    RegExp(
      '@(?:${pluginDesignSkippedAtRules.join('|')})'
      r'\s*\{[^}]*\}',
      caseSensitive: false,
    ),
    '',
  );
}

class _ApiUsage {
  final Set<String> methods;
  final Set<String> events;
  _ApiUsage({required this.methods, required this.events});
}

class _CssChunk {
  final String name;
  final String css;
  _CssChunk(this.name, this.css);
}
