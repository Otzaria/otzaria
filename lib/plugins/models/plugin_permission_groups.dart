import 'package:otzaria/plugins/models/plugin_manifest.dart';
import 'package:otzaria/plugins/models/plugin_valid_permissions.dart';

/// נושאי ההרשאות, לפי סדר ההצגה במסכי ההרשאות. [permissions] הן ההרשאות
/// של הנושא, גם הן לפי סדר ההצגה.
enum PluginPermissionGroup {
  uiComponents('רכיבים שהתוסף מוסיף לאוצריא', [
    pluginStartupContributionsPermission,
    'search.dialog',
    pluginSearchFieldActionsPermission,
    pluginLibraryBooksProvidePermission,
    'reader.toolbar',
    'reader.context_menu',
    'app.shortcuts',
    pluginNewTabPagePermission,
  ]),
  background('פעולה ברקע', [
    pluginRunOnStartupPermission,
    pluginBackgroundKeepAlivePermission,
  ]),
  networkAndComputer('אינטרנט, קבצים ומחשב', [
    pluginNetworkAccessPermission,
    'network.localhost',
    'app.open_url',
    'feedback.send_email',
    pluginClipboardReadPermission,
    'fs.user_files.read',
    'fs.user_files.write',
    pluginFolderAccessPermission,
    pluginLocalFontsPermission,
    'notifications.system',
    'ui.create_shortcut',
  ]),
  personalData('המידע האישי שלך', [
    'app.user_email.read',
    'notes.read',
    'notes.write',
    pluginBookmarksReadPermission,
    pluginBookmarksWritePermission,
    'history.read',
    'history.write',
    pluginWorkspaceReadPermission,
    pluginWorkspaceManagePermission,
  ]),
  libraryAndReading('ספרים, חיפוש ועיון', [
    'library.books.read',
    'library.content.read',
    pluginLinksReadPermission,
    pluginLibraryRefreshPermission,
    'search.fulltext.read',
    pluginSemanticReadPermission,
    'reader.open',
    'reader.highlight',
    pluginReaderLocalEditPermission,
    pluginReaderFixedPagePermission,
  ]),
  general('כללי', [
    'navigation.write',
    pluginOpenOtherPermission,
    pluginUsageReadPermission,
    'app.info.read',
    'settings.read',
    'calendar.read',
    pluginToolsReadPermission,
    'database.read',
    'published_data.write',
    'ui.feedback',
    'notifications.send',
    'plugin.storage.read',
    'plugin.storage.write',
  ]),
  events('עדכונים שהתוסף מקבל', [
    'events.subscribe:navigation.changed',
    'events.subscribe:reader.current_book_changed',
    'events.subscribe:reader.current_ref_changed',
    'events.subscribe:reader.selection_changed',
    'events.subscribe:reader.sectionContentChanged',
    'events.subscribe:reader.fixedPageChanged',
    'events.subscribe:search.completed',
    'events.subscribe:calendar.date_changed',
    'events.subscribe:calendar.city_changed',
    'events.subscribe:workspace.changed',
    'events.subscribe:settings.changed',
    'events.subscribe:theme.changed',
    'events.subscribe:ui.fullscreenChanged',
    'events.subscribe:plugin.permissions_changed',
  ]),

  /// הרשאות שאינן מוכרות לגרסה הזאת.
  other('הרשאות נוספות', []);

  const PluginPermissionGroup(this.title, this.permissions);

  final String title;
  final List<String> permissions;

  static PluginPermissionGroup of(String permission) => values.firstWhere(
    (group) => group.permissions.contains(permission),
    orElse: () => other,
  );
}

/// מסדר הרשאות לפי [PluginPermissionGroup], בלי תלות בסדר שבמניפסט.
List<String> orderedPluginPermissions(Iterable<String> permissions) {
  final requested = permissions.toSet();
  final known = [
    for (final group in PluginPermissionGroup.values)
      ...group.permissions.where(requested.contains),
  ];
  return [...known, ...requested.difference(known.toSet()).toList()..sort()];
}

/// ההרשאה ש-[permission] אינה פועלת כלל בלעדיה, או null.
///
/// `reader.toolbar`, `reader.context_menu` ו-`app.shortcuts` אינן כאן: תוסף
/// פתוח מוסיף דרכן רכיבים גם בלי `app.startup_contributions`.
String? pluginPermissionParent(String permission, PluginManifest manifest) {
  final parent = switch (permission) {
    'search.dialog' ||
    pluginSearchFieldActionsPermission ||
    pluginLibraryBooksProvidePermission => pluginStartupContributionsPermission,
    // תוסף מדור קודם, בלי contributes.startup, נטען ברקע לפי ההרשאה הזאת לבדה.
    pluginRunOnStartupPermission when manifest.startup?.isEmpty == false =>
      pluginStartupContributionsPermission,
    pluginBackgroundKeepAlivePermission => pluginRunOnStartupPermission,
    pluginNewTabPagePermission => 'navigation.write',
    _ => null,
  };
  return manifest.permissions.contains(parent) ? parent : null;
}

/// ההרשאה הראשונה בשרשרת שצריך לאשר כדי ש-[permission] תוכל לפעול, או null
/// אם כל ההרשאות שהיא תלויה בהן מאושרות.
String? missingPluginPermissionParent(
  String permission,
  PluginManifest manifest,
  bool Function(String permission) isGranted,
) {
  String? missing;
  var parent = pluginPermissionParent(permission, manifest);
  while (parent != null) {
    if (!isGranted(parent)) missing = parent;
    parent = pluginPermissionParent(parent, manifest);
  }
  return missing;
}
