import 'package:otzaria/plugins/models/plugin_manifest.dart';
import 'package:otzaria/plugins/models/plugin_startup_contributions.dart';
import 'package:otzaria/plugins/models/plugin_valid_permissions.dart';

/// אזור באוצריא שהמשתמש יכול למנוע מתוסף להציג בו רכיבים.
///
/// השם (`name`) נשמר ב-DB, ולכן אין לשנות ערך קיים.
enum PluginUiArea {
  /// כל ההקשרים של תפריט הלחיצה הימנית.
  contextMenus,

  /// פקדים בסרגל הקורא (`placement: primary`).
  readerToolbars,

  /// פריטים בתפריט "עוד פעולות", כולל פקדי סרגל שגולשים אליו ברוחב צר.
  overflowMenus,

  /// כפתורים בתוך שדות חיפוש.
  searchFields,

  /// שורות בחלון החיפוש וכפתורי הפעולה שלהן על התוצאות.
  searchDialog,

  /// מדורי תוצאות ממקור חיצוני והתאמות בתוך ספר.
  externalSearch,

  /// ספרי ספקים במסך הספרייה ומראי מקומות באיתור מקור.
  libraryLookup;

  static PluginUiArea? fromName(String name) {
    for (final area in values) {
      if (area.name == name) return area;
    }
    return null;
  }
}

/// האזורים שהתוסף יכול להוסיף בהם רכיבים לפי [manifest], כולל אלה שנפתחים לו
/// רק ברישום בזמן ריצה.
Set<PluginUiArea> pluginUiAreasOf(PluginManifest manifest) {
  final permissions = manifest.permissions;
  final startup = manifest.startup ?? const PluginStartupContributions();
  final areas = <PluginUiArea>{};

  if (permissions.contains('reader.context_menu')) {
    areas.add(PluginUiArea.contextMenus);
  }
  if (permissions.contains('reader.toolbar')) {
    areas.add(PluginUiArea.overflowMenus);
    if (startup.toolbarItems.isEmpty ||
        startup.toolbarItems.any((item) => item['placement'] != 'overflow')) {
      areas.add(PluginUiArea.readerToolbars);
    }
  }
  if (permissions.contains(pluginSearchFieldActionsPermission) &&
      startup.searchFieldActions.isNotEmpty) {
    areas.add(PluginUiArea.searchFields);
  }
  if (permissions.contains('search.dialog') &&
      startup.searchDialogItems.isNotEmpty) {
    areas.add(PluginUiArea.searchDialog);
  }
  if (_declaresResultsProvider(manifest) || _wakesForExternalSearch(startup)) {
    areas.add(PluginUiArea.externalSearch);
  }
  if (permissions.contains(pluginLibraryBooksProvidePermission) &&
      startup.libraryBooks.isNotEmpty) {
    areas.add(PluginUiArea.libraryLookup);
  }
  return areas;
}

/// ההרשאה הראשונה שחסרה לתוסף כדי להוסיף רכיבים ב-[area], או null כשהוא
/// יכול. רישום בזמן ריצה אינו תלוי ב-`app.startup_contributions`.
String? missingPermissionForUiArea(
  PluginUiArea area,
  PluginManifest manifest,
  bool Function(String permission) isGranted,
) {
  final required = switch (area) {
    PluginUiArea.contextMenus => const ['reader.context_menu'],
    PluginUiArea.readerToolbars ||
    PluginUiArea.overflowMenus => const ['reader.toolbar'],
    PluginUiArea.searchFields => const [
      pluginStartupContributionsPermission,
      pluginSearchFieldActionsPermission,
    ],
    PluginUiArea.searchDialog => const [
      pluginStartupContributionsPermission,
      'search.dialog',
    ],
    PluginUiArea.externalSearch when !_declaresResultsProvider(manifest) =>
      const ['reader.open'],
    // הספק רשום מהמניפסט או מהגשר: מספיק שאחד המסלולים פתוח.
    PluginUiArea.externalSearch when isGranted('reader.open') =>
      const <String>[],
    PluginUiArea.externalSearch => const [
      pluginStartupContributionsPermission,
      'search.dialog',
    ],
    PluginUiArea.libraryLookup => const [
      pluginStartupContributionsPermission,
      pluginLibraryBooksProvidePermission,
    ],
  };
  for (final permission in required) {
    if (!isGranted(permission)) return permission;
  }
  return null;
}

bool _declaresResultsProvider(PluginManifest manifest) =>
    manifest.permissions.contains('search.dialog') &&
    (manifest.startup?.searchDialogItems ?? const []).any(
      (item) => item['resultsProvider'] != null,
    );

bool _wakesForExternalSearch(PluginStartupContributions startup) =>
    startup.activationEvents.any(
      const {
        'search.external.requested',
        'reader.inBookSearch.requested',
      }.contains,
    );
