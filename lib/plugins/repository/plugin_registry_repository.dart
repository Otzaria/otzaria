import 'dart:async';

import 'package:otzaria/plugins/models/installed_plugin.dart';
import 'package:otzaria/plugins/models/plugin_group.dart';
import 'package:otzaria/plugins/models/plugin_permission_grant.dart';
import 'package:otzaria/plugins/models/plugin_published_record.dart';
import 'package:otzaria/plugins/models/plugin_valid_permissions.dart';
import 'package:otzaria/plugins/storage/plugin_system_database.dart';
import 'package:otzaria/plugins/utils/plugin_safe_mode.dart';

class PluginRegistryRepository {
  final PluginSystemDatabase _db;
  static final _groupChanges =
      StreamController<PluginRegistryRepository>.broadcast();

  /// חלונות באותו isolate מתרעננים אחרי שינוי בקבוצות או בסדר התוספים.
  static Stream<PluginRegistryRepository> get groupChanges =>
      _groupChanges.stream;

  static final _inventoryChanges = StreamController<bool>.broadcast();

  /// נורה אחרי כל שינוי במותקנים, במצבם או בהרשאותיהם, מכל חלון: לכל חלון
  /// PluginSystemBloc משלו, והרשימה שבו אינה מתעדכנת משינוי בחלון אחר.
  static Stream<void> get inventoryChanges => _inventoryChanges.stream;

  /// שינויים שהיומן אינו מפרסם לחלונות, למשל שינוי הרשאה או שחזור מגיבוי.
  static Stream<void> get inventoryChangesRequiringReload =>
      _inventoryChanges.stream.where((requiresReload) => requiresReload);

  static void notifyInventoryChanged({bool reloadPluginList = true}) =>
      _inventoryChanges.add(reloadPluginList);

  PluginRegistryRepository({PluginSystemDatabase? database})
    : _db = database ?? PluginSystemDatabase.instance;

  Future<List<PluginGroup>> getPluginGroups() => _db.getPluginGroups();

  Future<PluginGroupsSnapshot> getPluginGroupsSnapshot() =>
      _db.getPluginGroupsSnapshot();

  Future<void> restorePluginGroups(
    List<PluginGroup> groups, {
    required Set<String> pluginScope,
    required bool keepExisting,
    PluginGroupSection section = PluginGroupSection.plugins,
  }) async {
    await _db.restorePluginGroups(
      groups,
      pluginScope: pluginScope,
      keepExisting: keepExisting,
      section: section,
    );
    _groupChanges.add(this);
  }

  Future<PluginGroupsSnapshot> createPluginGroup(
    String name,
    List<String> pluginIds, {
    PluginGroupSection section = PluginGroupSection.plugins,
  }) async {
    final groups = await _db.createPluginGroup(
      name,
      pluginIds,
      section: section,
    );
    _groupChanges.add(this);
    return groups;
  }

  Future<PluginGroupsSnapshot> updatePluginGroup(
    PluginGroup group, {
    PluginGroup? expectedGroup,
  }) async {
    final groups = await _db.updatePluginGroup(
      group,
      expectedGroup: expectedGroup,
    );
    _groupChanges.add(this);
    return groups;
  }

  Future<PluginGroupsSnapshot> deletePluginGroup(String groupId) async {
    final groups = await _db.deletePluginGroup(groupId);
    _groupChanges.add(this);
    return groups;
  }

  Future<PluginGroupsSnapshot> movePluginToGroup(
    String pluginId,
    String? groupId, {
    PluginGroupSection section = PluginGroupSection.plugins,
  }) async {
    final groups = await _db.movePluginToGroup(
      pluginId,
      groupId,
      section: section,
    );
    _groupChanges.add(this);
    return groups;
  }

  Future<List<InstalledPlugin>> getAllPlugins() async {
    await PluginSafeMode.ready;
    final plugins = (await _db.getAllInstalledPlugins())
        .map(_sessionView)
        .toList();
    plugins.sort(InstalledPlugin.compareForDisplay);
    return plugins;
  }

  /// In safe mode every plugin reads as disabled for this session only; the
  /// saved flag is restored on write by [_keepSavedEnabled].
  static InstalledPlugin _sessionView(InstalledPlugin plugin) =>
      PluginSafeMode.isActive && plugin.enabled
      ? plugin.copyWith(enabled: false, savedEnabled: true)
      : plugin;

  /// Read-modify-write paths (reordering, permissions, updates) would
  /// otherwise persist the session-only disabled state.
  Future<InstalledPlugin> _keepSavedEnabled(InstalledPlugin plugin) async {
    await PluginSafeMode.ready;
    if (!PluginSafeMode.isActive) return plugin;
    final saved = await _db.getInstalledPlugin(plugin.pluginId);
    return saved == null ? plugin : plugin.copyWith(enabled: saved.enabled);
  }

  /// מחזיר את [InstalledPlugin.userOrder] שיש להקצות לתוסף חדש כך שהוא
  /// יצטרף בסוף הסדר הידני הקיים.
  ///
  /// • אם אף תוסף לא סודר ידנית — מחזיר `null` (התוסף ישתמש ב-manifest order).
  /// • אם כן — מחזיר `max(userOrder) + 1` כדי שהתוסף החדש יהיה אחרון.
  ///
  /// בלי זה, תוסף חדש (userOrder=null → effective=900) נכנס *לפני* כל
  /// הבלוק שסודר ידנית (effective ≥ 1000), והמשתמש מאבד את הסדר שלו.
  Future<int?> getNextUserOrderForNewPlugin() async {
    final plugins = await _db.getAllInstalledPlugins();
    int? maxOrder;
    for (final p in plugins) {
      final uo = p.userOrder;
      if (uo == null) continue;
      if (maxOrder == null || uo > maxOrder) maxOrder = uo;
    }
    return maxOrder == null ? null : maxOrder + 1;
  }

  /// שומר את בחירת ההפעלה, גם במצב בטוח. מחזיר false אם התוסף כבר הוסר.
  /// [recordTabClosure] — החלטה מפורשת של המשתמש: נרשמת ביומן הסגירות
  /// (#7883) באותה טרנזקציה.
  Future<bool> saveEnabledChoice(
    String pluginId,
    bool enabled, {
    bool reloadPluginList = true,
    bool recordTabClosure = false,
  }) async {
    final saved = await _db.updatePluginEnabled(
      pluginId,
      enabled,
      recordTabClosure: recordTabClosure,
    );
    if (saved) notifyInventoryChanged(reloadPluginList: reloadPluginList);
    return saved;
  }

  Future<InstalledPlugin?> getPlugin(String pluginId) async {
    await PluginSafeMode.ready;
    final plugin = await _db.getInstalledPlugin(pluginId);
    return plugin == null ? null : _sessionView(plugin);
  }

  Future<void> savePlugin(InstalledPlugin plugin) async {
    await _db.insertOrUpdatePlugin(await _keepSavedEnabled(plugin));
    notifyInventoryChanged();
  }

  Future<void> savePluginWithPermissions(
    InstalledPlugin plugin,
    Map<String, bool> permissions,
  ) async {
    final revoked = await _db.insertOrUpdatePluginWithPermissions(
      await _keepSavedEnabled(plugin),
      permissions,
    );
    if (revoked) revokePendingFileAccess(plugin.pluginId);
    if (permissions[pluginSemanticReadPermission] != true) {
      _revokeSemanticAccess(plugin.pluginId);
    }
    notifyInventoryChanged();
  }

  /// שומר התקנה חדשה רק למזהה פנוי, באותה טרנזקציה של ההרשאות.
  Future<void> createPluginWithPermissions(
    InstalledPlugin plugin,
    Map<String, bool> permissions,
  ) async {
    await _db.insertOrUpdatePluginWithPermissions(
      plugin,
      permissions,
      requireNewInstallation: true,
    );
    notifyInventoryChanged();
  }

  /// שדרוג אוטומטי מתחייב רק אם ההתקנה והחלטות המשתמש עדיין תואמות להכנה.
  Future<void> upgradePluginWithPermissions(
    InstalledPlugin plugin,
    Map<String, bool> permissions,
    InstalledPlugin expectedPlugin,
    Map<String, bool> expectedPermissions,
  ) async {
    final revoked = await _db.insertOrUpdatePluginWithPermissions(
      plugin,
      permissions,
      expectedPlugin: expectedPlugin,
      expectedPermissions: expectedPermissions,
    );
    if (revoked) revokePendingFileAccess(plugin.pluginId);
    if (permissions[pluginSemanticReadPermission] != true) {
      _revokeSemanticAccess(plugin.pluginId);
    }
    notifyInventoryChanged();
  }

  /// מוחק את הרשומה של [approved] רק אם הוא עדיין כפי שנקרא ו-
  /// [isStillApproved] מאשר זאת ברגע המחיקה. מחזיר האם נמחק. הנתונים נשארים
  /// עד [deleteRemovedPluginData], וההסרה נשארת פתוחה עד [finishRemoval].
  Future<bool> deletePlugin(
    InstalledPlugin approved, {
    bool Function()? isStillApproved,
    bool deleteCorrectionDrafts = false,
    bool reloadPluginList = true,
  }) async {
    if (approved.isDevelopment) {
      throw ArgumentError(
        'Cannot delete a development plugin. Use detachDevelopmentPlugin instead.',
      );
    }
    if (!await _db.removePluginIfApproved(
      approved,
      isStillApproved: isStillApproved,
      deleteCorrectionDrafts: deleteCorrectionDrafts,
    )) {
      return false;
    }
    _pluginDeleted(approved.pluginId, reloadPluginList: reloadPluginList);
    return true;
  }

  Future<List<PluginRemoval>> getPendingRemovals() => _db.getPendingRemovals();

  Future<void> deleteRemovedPluginData(String pluginId) =>
      _db.deleteRemovedPluginData(pluginId);

  Future<void> finishRemoval(String pluginId) =>
      _db.finishPluginRemoval(pluginId);

  void _pluginDeleted(String pluginId, {required bool reloadPluginList}) {
    revokePendingFileAccess(pluginId);
    _revokeSemanticAccess(pluginId);
    _groupChanges.add(this);
    notifyInventoryChanged(reloadPluginList: reloadPluginList);
  }

  /// מוחק את כל הנתונים שהתוסף אגר (KV, רשומות שפורסמו, לוג) ומשאיר את
  /// ההתקנה וההרשאות על כנן.
  Future<void> clearPluginData(String pluginId) async {
    await _db.clearPluginData(pluginId);
  }

  Future<List<InstalledPlugin>> getDevelopmentPlugins() async {
    final plugins = await getAllPlugins();
    return plugins.where((p) => p.isDevelopment).toList();
  }

  Future<void> saveDevelopmentPluginWithPermissions(
    InstalledPlugin plugin,
    Map<String, bool> permissions,
  ) async {
    if (!plugin.isDevelopment) {
      throw ArgumentError('Cannot save a packaged plugin as development');
    }
    if (plugin.devRootPath == null || plugin.devRootPath!.trim().isEmpty) {
      throw ArgumentError('Development plugin must have a valid devRootPath');
    }
    final revoked = await _db.insertOrUpdatePluginWithPermissions(
      await _keepSavedEnabled(plugin),
      permissions,
    );
    if (revoked) revokePendingFileAccess(plugin.pluginId);
    if (permissions[pluginSemanticReadPermission] != true) {
      _revokeSemanticAccess(plugin.pluginId);
    }
    notifyInventoryChanged();
  }

  Future<void> detachDevelopmentPlugin(
    String pluginId, {
    bool reloadPluginList = true,
    bool recordTabClosure = false,
  }) async {
    final plugin = await getPlugin(pluginId);
    if (plugin != null && !plugin.isDevelopment) {
      throw ArgumentError(
        'Cannot detach a packaged plugin. Use deletePlugin instead.',
      );
    }
    await _db.deletePlugin(pluginId, recordTabClosure: recordTabClosure);
    _pluginDeleted(pluginId, reloadPluginList: reloadPluginList);
  }

  Future<void> updateNavRailPinState(
    String pluginId,
    bool pinnedToNavRail,
  ) async {
    await _db.updatePluginNavRailPinState(pluginId, pinnedToNavRail);
    notifyInventoryChanged();
  }

  Future<void> updateShowInTools(String pluginId, bool showInTools) async {
    await _db.updatePluginShowInTools(pluginId, showInTools);
    notifyInventoryChanged();
  }

  /// שומר סדר מותאם אישית של תוספים לפי מיקומם ברשימה הנתונה.
  ///
  /// המיקום הראשון מקבל סדר 0, השני 1 וכן הלאה. מזהים שלא קיימים ב-DB
  /// יתעלמו בשקט (UPDATE ללא שורות תואמות).
  Future<void> reorderPlugins(List<String> orderedPluginIds) async {
    final ordering = <String, int>{
      for (var i = 0; i < orderedPluginIds.length; i++) orderedPluginIds[i]: i,
    };
    await _db.updatePluginsUserOrder(ordering);
    _groupChanges.add(this);
  }

  static final Map<String, int> _fileAccessGenerations = {};
  static final _fileAccessRevocations = <String, Set<void Function()>>{};

  /// דור הביטול משותף לכל מופעי התוסף, גם כשההרשאה בוטלה מחוץ לגשר.
  static int fileAccessGenerationForPlugin(String pluginId) =>
      _fileAccessGenerations[pluginId] ?? 0;

  /// רושם בקשת ביטול רק למשך פעולה שממתינה לתוצאה מחוץ לגשר.
  static void Function() onPendingFileAccessRevoked(
    String pluginId,
    void Function() cancel,
  ) {
    final callbacks = _fileAccessRevocations.putIfAbsent(pluginId, () => {});
    callbacks.add(cancel);
    return () {
      if (!identical(_fileAccessRevocations[pluginId], callbacks)) return;
      callbacks.remove(cancel);
      if (callbacks.isEmpty) _fileAccessRevocations.remove(pluginId);
    };
  }

  static void revokePendingFileAccess(String pluginId) {
    _fileAccessGenerations[pluginId] =
        fileAccessGenerationForPlugin(pluginId) + 1;
    _fileAccessRevocations.remove(pluginId)?.forEach((cancel) => cancel());
  }

  static final _semanticAccessGenerations = <String, int>{};
  static final _semanticAccessRevocations = <String, Set<void Function()>>{};

  /// מזהה ביטול גם כשבקשה עדיין מחכה לתשובת בדיקת ההרשאה.
  static int semanticAccessGeneration(String pluginId) =>
      _semanticAccessGenerations[pluginId] ?? 0;

  /// רושם ביטול לפעולה סמנטית ממתינה של התוסף.
  static void Function() onSemanticAccessRevoked(
    String pluginId,
    void Function() cancel,
  ) {
    final callbacks = _semanticAccessRevocations.putIfAbsent(
      pluginId,
      () => {},
    );
    callbacks.add(cancel);
    return () {
      callbacks.remove(cancel);
      if (callbacks.isEmpty &&
          identical(_semanticAccessRevocations[pluginId], callbacks)) {
        _semanticAccessRevocations.remove(pluginId);
      }
    };
  }

  static void _revokeSemanticAccess(String pluginId) {
    _semanticAccessGenerations[pluginId] =
        semanticAccessGeneration(pluginId) + 1;
    _semanticAccessRevocations.remove(pluginId)?.forEach((cancel) => cancel());
  }

  Future<void> setPermission(
    String pluginId,
    String permission,
    bool granted,
  ) async {
    await _db.setPermission(pluginId, permission, granted);
    if (!granted) revokePendingFileAccess(pluginId);
    if (!granted && permission == pluginSemanticReadPermission) {
      _revokeSemanticAccess(pluginId);
    }
    notifyInventoryChanged();
  }

  Future<bool> grantPromptedPermission(
    InstalledPlugin plugin,
    String permission, {
    bool Function()? isCurrent,
  }) async {
    final granted = await _db.grantPromptedPermission(
      plugin,
      permission,
      isCurrent: isCurrent,
    );
    if (granted) notifyInventoryChanged();
    return granted;
  }

  Future<void> clearNewTabPageRegistration(String pluginId) =>
      _db.clearNewTabPageRegistration(pluginId);

  Future<String?> getNewTabPageOwner() async {
    await PluginSafeMode.ready;
    if (PluginSafeMode.isActive) return null;
    return _db.getNewTabPageOwner();
  }

  Future<bool> grantNewTabPage(
    String pluginId, {
    required bool allowPreviouslyDenied,
    required String? expectedOwner,
    required void Function() onGranted,
    bool? newTab,
  }) => _db.grantNewTabPage(
    pluginId,
    allowPreviouslyDenied: allowPreviouslyDenied,
    expectedOwner: expectedOwner,
    onGranted: onGranted,
    newTab: newTab,
  );

  Future<bool?> getPermission(String pluginId, String permission) async {
    if (pluginBaselinePermissions.contains(permission)) return true;
    final stored = await _db.getPermission(pluginId, permission);
    if (stored != null) return stored;
    // תוסף ותיק: החלטה שנשמרה על ההרשאה הישנה מכסה את זו שפוצלה ממנה.
    final legacy = pluginLegacyPermissionAliases[permission];
    if (legacy == null) return null;
    return _db.getPermission(pluginId, legacy);
  }

  /// שמות ההרשאות המוענקות בפועל, כולל הרשאות הבסיס האוטומטיות.
  Future<List<String>> getGrantedPermissionNames(String pluginId) async {
    final grants = await getPluginPermissions(pluginId);
    return withBaselinePermissions(
      grants.where((g) => g.granted).map((g) => g.permission),
    );
  }

  Future<List<PluginPermissionGrant>> getPluginPermissions(
    String pluginId,
  ) async {
    return _db.getPluginPermissions(pluginId);
  }

  Future<void> setKV(
    String pluginId,
    String namespace,
    String key,
    String valueJson,
  ) async {
    await _db.setPluginKV(pluginId, namespace, key, valueJson);
  }

  /// מעדכן חברות ברשימת מחרוזות באופן אטומי במסד.
  Future<void> updateKVStringList(
    String pluginId,
    String namespace,
    String key,
    String item, {
    required bool include,
  }) => _db.updatePluginKVStringList(
    pluginId,
    namespace,
    key,
    item,
    include: include,
  );

  Future<String?> getKV(String pluginId, String namespace, String key) async {
    return _db.getPluginKV(pluginId, namespace, key);
  }

  /// קריאה מרוכזת: שאילתה אחת לכל המפתחות. מפתח חסר אינו במפה המוחזרת.
  Future<Map<String, String>> getKVMany(
    String pluginId,
    String namespace,
    Iterable<String> keys,
  ) async {
    return _db.getPluginKVMany(pluginId, namespace, keys);
  }

  Future<void> removeKV(String pluginId, String namespace, String key) async {
    await _db.removePluginKV(pluginId, namespace, key);
  }

  Future<List<String>> listKVKeys(String pluginId, String namespace) async {
    return _db.listPluginKVKeys(pluginId, namespace);
  }

  Future<void> publishRecord(
    String pluginId,
    String type,
    String scope,
    String recordKey,
    String payloadJson,
    String? expiresAt,
  ) async {
    await _db.publishRecord(
      pluginId,
      type,
      scope,
      recordKey,
      payloadJson,
      expiresAt,
    );
  }

  Future<void> unpublishRecord(
    String pluginId,
    String type,
    String scope,
    String recordKey,
  ) async {
    await _db.unpublishRecord(pluginId, type, scope, recordKey);
  }

  Future<List<PluginPublishedRecord>> getPluginPublishedRecords(
    String pluginId,
  ) async {
    return _db.getPluginPublishedRecords(pluginId);
  }

  /// האם יש תוסף מופעל בסשן הזה (במצב בטוח — אף אחד).
  Future<bool> hasEnabledPlugin() async {
    await PluginSafeMode.ready;
    if (PluginSafeMode.isActive) return false;
    return _db.hasEnabledPlugin();
  }

  /// מחזיר האם התוסף מופעל. null = לא נמצא (=treat as disabled).
  Future<bool> getIsEnabled(String pluginId) async {
    await PluginSafeMode.ready;
    if (PluginSafeMode.isActive) return false;
    final plugin = await _db.getInstalledPlugin(pluginId);
    return plugin?.enabled ?? false;
  }
}
