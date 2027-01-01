import 'dart:convert';

import 'package:otzaria/plugins/models/plugin_manifest.dart';

enum PluginWindowsStorageOrigin { isolated, legacyFile, legacyHeadless }

class InstalledPlugin {
  final String pluginId;
  final String name;
  final String version;
  final String installPath;
  final String entrypointPath;
  final String? iconPath;

  /// Whether the plugin runs in this session.
  final bool enabled;

  /// The user's stored choice. Differs from [enabled] only in safe mode, where
  /// every plugin is kept from running; settings show and edit this value.
  final bool savedEnabled;
  final bool pinned;
  final bool pinnedToNavRail;

  /// האם התוסף מוצג בחלונית ההרחבות. ברירת מחדל: true.
  /// בניגוד ל-[enabled] שמשבית את הריצה, שדה זה רק שולט בהצגה בחלונית —
  /// הסרגל אינו מושפע.
  final bool showInTools;

  /// האם הרשאת גישה לרשת (`network.access`) הוענקה בפועל על-ידי המשתמש.
  /// שונה מ-[requiresNetwork] שמשקף את ההצהרה במניפסט בלבד.
  final bool networkAccessGranted;

  /// האם הרשאת הריצה ברקע (`app.run_on_startup`) הוענקה בפועל.
  final bool runOnStartupGranted;
  final PluginManifest manifest;
  final DateTime installedAt;
  final DateTime updatedAt;

  final PluginWindowsStorageOrigin? windowsStorageOrigin;

  /// Recorded only for new Linux disk installs. Older builds wrote
  /// [windowsStorageOrigin] on all platforms regardless of the origin used.
  final bool linuxIsolatedStorage;

  /// Existing rows predate this field. Resolve it using their previous entry
  /// type on the first update so future manifest changes keep the origin.
  PluginWindowsStorageOrigin get resolvedWindowsStorageOrigin =>
      windowsStorageOrigin ??
      (isLocalhostDev
          ? PluginWindowsStorageOrigin.isolated
          : manifest.headless
          ? PluginWindowsStorageOrigin.legacyHeadless
          : PluginWindowsStorageOrigin.legacyFile);
  final String sourceType;
  final String? devRootPath;

  /// סדר מותאם אישית שנקבע ע"י המשתמש (גרירה ושחרור). `null` = להשתמש
  /// בסדר ברירת המחדל מתוך המניפסט ([PluginManifest.toolTabOrder]).
  ///
  /// הערכים נשמרים כאינדקסים פשוטים (0,1,2...) ומומרים בתצוגה לטווח
  /// גבוה שמונע התנגשות מספרית עם סדרי הכלים המובנים — ראו
  /// [effectiveToolTabOrder] ו-[userOrderToolTabOffset].
  final int? userOrder;

  /// בסיס הסדר עבור תוספים בעלי [userOrder]. ערך גבוה מספיק כדי שכל הכלים
  /// המובנים (`builtin.*`, סדרים 10-100) יישארו בטווח מספרי נפרד.
  static const int userOrderToolTabOffset = 1000;

  /// הסדר האפקטיבי שבו יוצג התוסף ברשימת התוספים. אם המשתמש קבע סדר ידני
  /// משתמשים בו (עם [userOrderToolTabOffset] כדי לשמור על טווח נפרד מהכלים
  /// המובנים); אחרת משתמשים בערך מהמניפסט.
  int get effectiveToolTabOrder => userOrder != null
      ? userOrderToolTabOffset + userOrder!
      : manifest.toolTabOrder;

  /// אותו סדר בתצוגה ובכתיבות קיבוץ: סדר ידני/מניפסט, זמן התקנה ומזהה.
  static int compareForDisplay(InstalledPlugin a, InstalledPlugin b) {
    final orderCmp = a.effectiveToolTabOrder.compareTo(b.effectiveToolTabOrder);
    if (orderCmp != 0) return orderCmp;
    final timeCmp = a.installedAt.compareTo(b.installedAt);
    if (timeCmp != 0) return timeCmp;
    return a.pluginId.compareTo(b.pluginId);
  }

  /// האם זו אותה התקנה בדיוק: עדכון והתקנה מחדש כותבים תיקייה חדשה, ושחזור
  /// מגיבוי זמן עדכון חדש.
  bool isSameInstallation(InstalledPlugin other) =>
      pluginId == other.pluginId &&
      installPath == other.installPath &&
      installedAt.isAtSameMomentAs(other.installedAt) &&
      updatedAt.isAtSameMomentAs(other.updatedAt);

  /// האם לתוסף יש דף — כרטיסייה, כניסה בחלונית ההרחבות והצמדה לסרגל הניווט.
  bool get hasToolPage => !manifest.headless;

  /// נתיב קובץ הכניסה לריצת רקע (`app.run_on_startup`). אם התוסף הצהיר על
  /// background.entrypoint קליל (ללא UI) משתמשים בו; אחרת נופלים לקובץ הכניסה
  /// הרגיל, כך שתוספי רקע קיימים ממשיכים לעבוד ללא שינוי.
  String get backgroundEntrypointPath =>
      manifest.backgroundEntrypoint ?? entrypointPath;

  bool get isLocalhostDev => sourceType == 'localhost_dev';
  bool get isDevelopment => sourceType == 'development' || isLocalhostDev;
  String get resolvedRootPath =>
      sourceType == 'development' ? devRootPath! : installPath;

  /// האם התוסף מצהיר על שימוש ברשת. תוסף כזה מוסתר מהממשק במצב 'מנותק'
  /// (`SettingsState.isOfflineMode`) רק אם [networkAccessGranted] דלוק.
  bool get requiresNetwork => manifest.networkEnabled;

  /// האם להסתיר/לחסום את התוסף במצב 'מנותק'. אם המשתמש כיבה את הרשאת הרשת
  /// התוסף אינו ניגש לרשת, ולכן חייב להישאר זמין ולהיפתח גם במצב מנותק.
  /// כך גם תוסף שהצהיר שהרשת אינה הכרחית לו (`network.required: false`):
  /// במצב מנותק שערי הרשת חוסמים אותו (`evaluatePluginNetworkAccess`).
  bool get blockedInOfflineMode =>
      requiresNetwork && networkAccessGranted && manifest.networkRequired;

  InstalledPlugin({
    required this.pluginId,
    required this.name,
    required this.version,
    required this.installPath,
    required this.entrypointPath,
    this.iconPath,
    required this.enabled,
    bool? savedEnabled,
    required this.pinned,
    this.pinnedToNavRail = false,
    this.showInTools = true,
    this.networkAccessGranted = false,
    this.runOnStartupGranted = false,
    required this.manifest,
    required this.installedAt,
    required this.updatedAt,
    this.windowsStorageOrigin,
    this.linuxIsolatedStorage = false,
    this.sourceType = 'packaged',
    this.devRootPath,
    this.userOrder,
  }) : savedEnabled = savedEnabled ?? enabled;

  factory InstalledPlugin.fromDbMap(Map<String, dynamic> map) {
    final manifest = PluginManifest.fromJson(
      jsonDecode(map['manifest_json'] as String),
    );
    return InstalledPlugin(
      pluginId: map['plugin_id'] as String,
      name: map['name'] as String,
      version: map['version'] as String,
      installPath: map['install_path'] as String,
      entrypointPath: map['entrypoint_path'] as String,
      iconPath: map['icon_path'] as String?,
      enabled: (map['enabled'] as int) != 0,
      pinned: (map['pinned'] as int) != 0,
      pinnedToNavRail: ((map['pinned_to_nav_rail'] as int?) ?? 0) != 0,
      showInTools: ((map['hidden_from_tools'] as int?) ?? 0) == 0,
      networkAccessGranted: ((map['network_access_granted'] as int?) ?? 0) != 0,
      runOnStartupGranted: ((map['run_on_startup_granted'] as int?) ?? 0) != 0,
      manifest: manifest,
      installedAt: DateTime.parse(map['installed_at'] as String),
      updatedAt: DateTime.parse(map['updated_at'] as String),
      windowsStorageOrigin: PluginWindowsStorageOrigin.values
          .where((origin) => origin.name == map['windows_storage_origin'])
          .firstOrNull,
      linuxIsolatedStorage: map['linux_isolated_storage'] == 1,
      sourceType: map['source_type'] as String? ?? 'packaged',
      devRootPath: map['dev_root_path'] as String?,
      userOrder: map['user_order'] as int?,
    );
  }

  Map<String, dynamic> toDbMap() {
    return {
      'plugin_id': pluginId,
      'name': name,
      'version': version,
      'install_path': installPath,
      'entrypoint_path': entrypointPath,
      'icon_path': iconPath,
      'enabled': enabled ? 1 : 0,
      'pinned': pinned ? 1 : 0,
      'pinned_to_nav_rail': pinnedToNavRail ? 1 : 0,
      'hidden_from_tools': showInTools ? 0 : 1,
      'manifest_json': jsonEncode(manifest.toJson()),
      'installed_at': installedAt.toIso8601String(),
      'updated_at': updatedAt.toIso8601String(),
      'windows_storage_origin': windowsStorageOrigin?.name,
      'linux_isolated_storage': linuxIsolatedStorage ? 1 : 0,
      'source_type': sourceType,
      'dev_root_path': devRootPath,
      'user_order': userOrder,
    };
  }

  InstalledPlugin copyWith({
    String? pluginId,
    String? name,
    String? version,
    String? installPath,
    String? entrypointPath,
    String? iconPath,
    bool? enabled,
    bool? savedEnabled,
    bool? pinned,
    bool? pinnedToNavRail,
    bool? showInTools,
    bool? networkAccessGranted,
    bool? runOnStartupGranted,
    PluginManifest? manifest,
    DateTime? installedAt,
    DateTime? updatedAt,
    String? sourceType,
    String? devRootPath,
    bool clearDevRootPath = false,
    int? userOrder,
    bool clearUserOrder = false,
  }) {
    return InstalledPlugin(
      pluginId: pluginId ?? this.pluginId,
      name: name ?? this.name,
      version: version ?? this.version,
      installPath: installPath ?? this.installPath,
      entrypointPath: entrypointPath ?? this.entrypointPath,
      iconPath: iconPath ?? this.iconPath,
      enabled: enabled ?? this.enabled,
      savedEnabled: savedEnabled ?? enabled ?? this.savedEnabled,
      pinned: pinned ?? this.pinned,
      pinnedToNavRail: pinnedToNavRail ?? this.pinnedToNavRail,
      showInTools: showInTools ?? this.showInTools,
      networkAccessGranted: networkAccessGranted ?? this.networkAccessGranted,
      runOnStartupGranted: runOnStartupGranted ?? this.runOnStartupGranted,
      manifest: manifest ?? this.manifest,
      installedAt: installedAt ?? this.installedAt,
      updatedAt: updatedAt ?? this.updatedAt,
      windowsStorageOrigin: manifest == null
          ? windowsStorageOrigin
          : resolvedWindowsStorageOrigin,
      linuxIsolatedStorage: linuxIsolatedStorage,
      sourceType: sourceType ?? this.sourceType,
      devRootPath: clearDevRootPath ? null : (devRootPath ?? this.devRootPath),
      userOrder: clearUserOrder ? null : (userOrder ?? this.userOrder),
    );
  }
}

/// סינון תוספים לפי מצב 'מנותק' של אוצריא — תוסף שדורש אינטרנט מוסתר מהממשק
/// במצב 'מנותק' רק אם הרשאת הרשת שלו הוענקה בפועל; אם המשתמש כיבה אותה
/// התוסף אינו ניגש לרשת, ולכן ממשיך להופיע.
extension OfflineModePluginFilter on List<InstalledPlugin> {
  List<InstalledPlugin> filterForOfflineMode(bool isOfflineMode) {
    if (!isOfflineMode) return this;
    return where((p) => !p.blockedInOfflineMode).toList();
  }
}
