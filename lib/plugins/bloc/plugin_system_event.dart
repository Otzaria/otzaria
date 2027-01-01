import 'dart:async';

import 'package:equatable/equatable.dart';
import 'package:otzaria/plugins/models/installed_plugin.dart';
import 'package:otzaria/plugins/plugin_constants.dart';
import 'package:otzaria/plugins/models/plugin_group.dart';
import 'package:otzaria/plugins/models/plugin_manifest.dart';
import 'package:otzaria/plugins/services/plugin_install_report_service.dart';

sealed class PluginSystemEvent extends Equatable {
  const PluginSystemEvent();

  @override
  List<Object?> get props => [];
}

class LoadPlugins extends PluginSystemEvent {}

/// רישום התוספים שהמתקין ארז, אם עדיין לא נרשמו.
class SeedBundledPlugins extends PluginSystemEvent {
  const SeedBundledPlugins();
}

class InstallPluginRequested extends PluginSystemEvent {
  final String archivePath;
  final bool forceOverwrite;
  final bool isUserInitiated;
  final bool requireNewInstallation;

  /// הבקשה הגיעה בקישור install-local, והתוצאה נרשמת ב-plugin_install_results.jsonl.
  final bool recordsResult;

  const InstallPluginRequested(
    this.archivePath, {
    this.forceOverwrite = false,
    this.isUserInitiated = false,
    this.recordsResult = false,
  }) : requireNewInstallation = false;

  /// פותח אישור התקנה לחבילה חדשה שנבחרה בבקשה מממשק החנות.
  const InstallPluginRequested.fromPluginPicker(this.archivePath)
    : forceOverwrite = true,
      isUserInitiated = false,
      recordsResult = false,
      requireNewInstallation = true;

  @override
  List<Object?> get props => [
    archivePath,
    forceOverwrite,
    isUserInitiated,
    recordsResult,
    requireNewInstallation,
  ];
}

/// המשתמש סירב לדרוס תוסף שכבר מותקן באותה גרסה.
class PluginOverwriteDeclined extends PluginSystemEvent {
  final String archivePath;
  const PluginOverwriteDeclined(this.archivePath);

  @override
  List<Object?> get props => [archivePath];
}

class InstallRemotePluginRequested extends PluginSystemEvent {
  final String downloadUrl;
  final bool forceOverwrite;

  /// הקשר דיווח תוצאה חזרה לאתר החנות (טוקן + callback). null = ללא דיווח.
  final PluginInstallReportContext? reportContext;

  /// ההתקנה יזומה ע"י תוסף (`plugin.requestInstall`) ולא ע"י המשתמש. במצב
  /// כזה ההורדה מוגבלת למארחי החנות בכל hop, כולל אחרי redirect.
  final bool storeOnly;

  /// התוכנה עצמה ציירה את הכפתור וקיבלה את ההקשה (צ'יפ העדכון, כרטיס ניהול
  /// התוספים). ברירת המחדל false: מסלול חדש יקבל דיאלוג עד שיוחלט אחרת.
  final bool isUserInitiated;

  /// אסימון האמון שהחנות מסרה לגרסה המוצעת (עדכון מהחנות).
  final String? trustToken;

  const InstallRemotePluginRequested(
    this.downloadUrl, {
    this.forceOverwrite = false,
    this.reportContext,
    this.storeOnly = false,
    this.isUserInitiated = false,
    this.trustToken,
  });

  @override
  List<Object?> get props => [
    downloadUrl,
    forceOverwrite,
    reportContext?.token,
    reportContext?.callbackUrl,
    storeOnly,
    isUserInitiated,
    trustToken,
  ];
}

class ConfirmPluginInstall extends PluginSystemEvent {
  final String tempDirPath;
  final PluginManifest manifest;
  final bool requireNewInstallation;

  /// מיפוי הרשאה → האם הוענקה. הרשאות עם ערך false יישמרו כחסומות.
  final Map<String, bool> grantedPermissions;
  final PluginInstallReportContext? reportContext;

  /// גרסה מותקנת קודמת — null אם זו התקנה ראשונה. נושא את ההבחנה מדיאלוג
  /// האישור אל הודעת הסיום ואל הדיווח לאתר.
  final String? previousVersion;

  const ConfirmPluginInstall(
    this.tempDirPath,
    this.manifest,
    this.grantedPermissions, {
    this.reportContext,
    this.previousVersion,
    this.requireNewInstallation = false,
  });

  bool get isUpdate => previousVersion != null;

  @override
  List<Object?> get props => [
    tempDirPath,
    manifest,
    grantedPermissions,
    reportContext?.token,
    reportContext?.callbackUrl,
    previousVersion,
    requireNewInstallation,
  ];
}

class CancelPluginInstall extends PluginSystemEvent {
  final String tempDirPath;
  final PluginInstallReportContext? reportContext;
  const CancelPluginInstall(this.tempDirPath, {this.reportContext});

  @override
  List<Object?> get props => [
    tempDirPath,
    reportContext?.token,
    reportContext?.callbackUrl,
  ];
}

/// הסרת תוסף אחד או יותר אחרי אישור אחד. תוסף פיתוח רק מנותק. תוסף שהסרתו
/// נכשלה אינו עוצר את האחרים, ובסוף מוצגת הודעה אחת.
class UninstallPluginsRequested extends PluginSystemEvent {
  /// ההתקנות שהמשתמש אישר להסיר. התקנה שהוחלפה מאז באותו מזהה אינה מוסרת.
  final List<InstalledPlugin> plugins;

  /// להסיר רק מי שעדיין אינו בשימוש ברגע ההסרה.
  final bool onlyIfUnused;

  /// תוספים שסומנו במפורש כשהיו בשימוש, ולכן הוחרגו מבדיקת אי-שימוש.
  final Set<String> chosenInUse;

  bool requiresUnused(String pluginId) =>
      onlyIfUnused && !chosenInUse.contains(pluginId);

  /// רק כשהמשתמש אישר במפורש גם את מחיקת טיוטות התיקון שלא נשלחו.
  final bool deleteCorrectionDrafts;

  /// מופעים עם שינויים שלא נשמרו שהמשתמש ראה באזהרה ואישר (#7883).
  final Set<PluginInstanceKey> acceptedUnsaved;
  const UninstallPluginsRequested(
    this.plugins, {
    this.deleteCorrectionDrafts = false,
    this.onlyIfUnused = false,
    this.chosenInUse = const {},
    this.acceptedUnsaved = const {},
  });

  @override
  List<Object?> get props => [
    for (final plugin in plugins) ...[
      plugin.pluginId,
      plugin.installedAt,
      plugin.installPath,
      plugin.updatedAt,
    ],
    deleteCorrectionDrafts,
    onlyIfUnused,
    chosenInUse,
    acceptedUnsaved,
  ];
}

/// איפוס כל הנתונים שהתוסף אגר (KV, רשומות שפורסמו, התראות, קבצים) בלי להסירו.
class ResetPluginDataRequested extends PluginSystemEvent {
  final String pluginId;

  /// רק כשהמשתמש אישר במפורש גם את מחיקת טיוטות התיקון שלא נשלחו.
  final bool deleteCorrectionDrafts;
  const ResetPluginDataRequested(
    this.pluginId, {
    this.deleteCorrectionDrafts = false,
  });

  @override
  List<Object?> get props => [pluginId, deleteCorrectionDrafts];
}

class EnablePluginRequested extends PluginSystemEvent {
  final String pluginId;
  const EnablePluginRequested(this.pluginId);

  @override
  List<Object?> get props => [pluginId];
}

class DisablePluginRequested extends PluginSystemEvent {
  final String pluginId;

  /// מופעים עם שינויים שלא נשמרו שהמשתמש ראה באזהרה ואישר (#7883).
  final Set<PluginInstanceKey> acceptedUnsaved;
  const DisablePluginRequested(
    this.pluginId, {
    this.acceptedUnsaved = const {},
  });

  @override
  List<Object?> get props => [pluginId, acceptedUnsaved];
}

class SetPluginPermissionRequested extends PluginSystemEvent {
  final String pluginId;
  final String permission;
  final bool granted;

  const SetPluginPermissionRequested({
    required this.pluginId,
    required this.permission,
    required this.granted,
  });

  @override
  List<Object?> get props => [pluginId, permission, granted];
}

class PinPluginToNavRailRequested extends PluginSystemEvent {
  final String pluginId;
  const PinPluginToNavRailRequested(this.pluginId);

  @override
  List<Object?> get props => [pluginId];
}

class UnpinPluginFromNavRailRequested extends PluginSystemEvent {
  final String pluginId;
  const UnpinPluginFromNavRailRequested(this.pluginId);

  @override
  List<Object?> get props => [pluginId];
}

/// קובע האם תוסף מוצג בחלונית ההרחבות.
class SetPluginShowInToolsRequested extends PluginSystemEvent {
  final String pluginId;
  final bool showInTools;

  const SetPluginShowInToolsRequested({
    required this.pluginId,
    required this.showInTools,
  });

  @override
  List<Object?> get props => [pluginId, showInTools];
}

class ReorderPluginsRequested extends PluginSystemEvent {
  /// רשימת מזהי תוספים בסדר החדש שנקבע ע"י המשתמש.
  final List<String> orderedPluginIds;
  const ReorderPluginsRequested(this.orderedPluginIds);

  @override
  List<Object?> get props => [orderedPluginIds];
}

class RefreshPlugins extends PluginSystemEvent {}

sealed class PluginGroupsEvent extends PluginSystemEvent {
  final Completer<void>? completion;

  const PluginGroupsEvent({this.completion});
}

class LoadPluginGroups extends PluginGroupsEvent {
  const LoadPluginGroups();
}

class CreatePluginGroupRequested extends PluginGroupsEvent {
  final String name;
  final List<String> pluginIds;
  final PluginGroupSection section;

  const CreatePluginGroupRequested({
    required this.name,
    required this.pluginIds,
    this.section = PluginGroupSection.plugins,
    super.completion,
  });

  @override
  List<Object?> get props => [name, pluginIds, section, completion];
}

class UpdatePluginGroupRequested extends PluginGroupsEvent {
  final String groupId;
  final String name;
  final List<String> pluginIds;
  final PluginGroupSection section;
  final PluginGroup? expectedGroup;

  const UpdatePluginGroupRequested({
    required this.groupId,
    required this.name,
    required this.pluginIds,
    this.section = PluginGroupSection.plugins,
    this.expectedGroup,
    super.completion,
  });

  @override
  List<Object?> get props => [
    groupId,
    name,
    pluginIds,
    section,
    expectedGroup,
    completion,
  ];
}

class DeletePluginGroupRequested extends PluginGroupsEvent {
  final String groupId;

  const DeletePluginGroupRequested(this.groupId, {super.completion});

  @override
  List<Object?> get props => [groupId, completion];
}

/// [pluginId] הוא מזהה כלי מובנה כש-[section] הוא כלים.
class MovePluginToGroupRequested extends PluginGroupsEvent {
  final String pluginId;
  final String? groupId;
  final PluginGroupSection section;

  const MovePluginToGroupRequested({
    required this.pluginId,
    this.groupId,
    this.section = PluginGroupSection.plugins,
    super.completion,
  });

  @override
  List<Object?> get props => [pluginId, groupId, section, completion];
}

class LoadDevelopmentPluginRequested extends PluginSystemEvent {
  final String directoryPath;
  const LoadDevelopmentPluginRequested(this.directoryPath);

  @override
  List<Object?> get props => [directoryPath];
}

class DetachDevelopmentPluginRequested extends PluginSystemEvent {
  final String pluginId;

  /// מופעים עם שינויים שלא נשמרו שהמשתמש ראה באזהרה ואישר (#7883).
  final Set<PluginInstanceKey> acceptedUnsaved;
  const DetachDevelopmentPluginRequested(
    this.pluginId, {
    this.acceptedUnsaved = const {},
  });

  @override
  List<Object?> get props => [pluginId, acceptedUnsaved];
}

class ReloadDevelopmentPluginRequested extends PluginSystemEvent {
  final String pluginId;
  const ReloadDevelopmentPluginRequested(this.pluginId);

  @override
  List<Object?> get props => [pluginId];
}

class DevelopmentPluginManifestChanged extends PluginSystemEvent {
  final String pluginId;
  const DevelopmentPluginManifestChanged(this.pluginId);

  @override
  List<Object?> get props => [pluginId];
}

/// השוואה חד-פעמית של הגרסה הרשומה לתוספי פיתוח מול manifest.json שבתיקייה.
/// ה-watcher (`PluginDevWatchService`) מרענן את הרשומה רק בזמן שהתוכנה רצה,
/// ולכן bump שנעשה כשהיא הייתה סגורה נשאר תקוע — ו-`plugin.listInstalled`
/// מדווח גרסה ישנה. מכאן העדכון נעשה דרך `DevelopmentPluginManifestChanged`,
/// אותו נתיב בדיוק של ה-watcher.
class RescanDevelopmentManifests extends PluginSystemEvent {
  const RescanDevelopmentManifests();
}

class ConfirmDevPluginInstall extends PluginSystemEvent {
  final PluginManifest manifest;
  final String sourcePath;
  final String sourceType;
  final Map<String, bool> grantedPermissions;

  /// גרסה מותקנת קודמת — null אם זו התקנה ראשונה.
  final String? previousVersion;

  const ConfirmDevPluginInstall({
    required this.manifest,
    required this.sourcePath,
    required this.sourceType,
    required this.grantedPermissions,
    this.previousVersion,
  });

  bool get isUpdate => previousVersion != null;

  @override
  List<Object?> get props => [
    manifest,
    sourcePath,
    sourceType,
    grantedPermissions,
    previousVersion,
  ];
}

class LoadLocalhostPluginRequested extends PluginSystemEvent {
  final String baseUrl;
  const LoadLocalhostPluginRequested(this.baseUrl);

  @override
  List<Object?> get props => [baseUrl];
}
