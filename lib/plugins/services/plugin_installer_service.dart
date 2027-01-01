import 'dart:io';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:otzaria/plugins/services/plugin_archive_extractor.dart';
import 'package:otzaria/core/app_paths.dart';
import 'package:otzaria/core/diagnostics/native_incident_context.dart';
import 'package:otzaria/plugins/models/installed_plugin.dart';
import 'package:otzaria/plugins/models/plugin_manifest.dart';
import 'package:otzaria/plugins/models/plugin_store_trust.dart';
import 'package:otzaria/plugins/models/plugin_valid_permissions.dart';
import 'package:otzaria/update/app_release_version.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:otzaria/plugins/repository/plugin_registry_repository.dart';
import 'package:otzaria/plugins/services/plugin_correction_session_service.dart';
import 'package:otzaria/plugins/storage/plugin_system_database.dart';
import 'package:otzaria/tools/calendar/services/calendar_alerts_client.dart';
import 'package:otzaria/plugins/services/plugin_manifest_validator.dart';
import 'package:otzaria/plugins/services/plugin_extended_validator.dart';
import 'package:otzaria/plugins/utils/plugin_version_utils.dart';
import 'package:otzaria/plugins/services/plugin_crash_guard.dart';
import 'package:otzaria/plugins/services/plugin_installation_lock.dart';
import 'package:otzaria/plugins/services/plugin_trust_store.dart';
import 'package:otzaria/plugins/services/plugin_trust_token.dart';

import 'dart:isolate';

class PluginOverwriteException implements Exception {
  final String pluginName;
  final String version;
  PluginOverwriteException(this.pluginName, this.version);
}

class PluginNewerVersionInstalledException implements Exception {
  final String pluginName;
  final String requestedVersion;
  final String installedVersion;
  final String? pluginId;

  PluginNewerVersionInstalledException(
    this.pluginName,
    this.requestedVersion,
    this.installedVersion, {
    this.pluginId,
  });
}

/// התוסף מצהיר על טווח גרסאות אוצריא שהגרסה המותקנת מחוצה לו.
class PluginIncompatibleAppVersionException implements Exception {
  final String message;
  PluginIncompatibleAppVersionException(this.message);

  @override
  String toString() => message;
}

class PreparedInstall {
  final PluginManifest manifest;
  final String tempDirPath;
  final bool isOverwrite;

  /// גרסה מותקנת קודמת — null אם זו התקנה ראשונה.
  final String? previousVersion;

  /// החלטות ההרשאה השמורות של הגרסה המותקנת. הרשאה שאינה במפה היא חדשה.
  final Map<String, bool> previousGrantedPermissions;

  /// SHA-256 (hex קטן) של בתי הארכיון; נרשם רק כשההתקנה מסתיימת בהצלחה.
  final String? archiveSha256;

  PreparedInstall(
    this.manifest,
    this.tempDirPath,
    this.isOverwrite, {
    this.previousVersion,
    this.previousGrantedPermissions = const {},
    this.archiveSha256,
  });
}

/// מה שנדרש לרישום הארכיון בסיום ההתקנה, לפי תיקיית החילוץ.
typedef _PendingArtifact = ({
  String sha256,
  String? sidecarToken,
  String? storeToken,
});

/// התוסף הוסר, אבל שלב בניקוי שאחרי ההסרה נכשל ויושלם בהפעלה הבאה.
class PluginRemovalUnfinished implements Exception {
  const PluginRemovalUnfinished(this.cause);

  final Object cause;

  @override
  String toString() => '$cause';
}

class PluginInstallerService {
  final PluginRegistryRepository _repository;
  final PluginTrustStore _trustStore;
  final CalendarAlertsClient? _alertsOverride;
  late final CalendarAlertsClient _alerts =
      _alertsOverride ?? CalendarAlertsClient.forCurrentWindow();
  final Map<String, _PendingArtifact> _pendingArtifacts = {};

  PluginInstallerService({
    PluginRegistryRepository? repository,
    PluginTrustStore? trustStore,
    CalendarAlertsClient? alertsClient,
  }) : _repository = repository ?? PluginRegistryRepository(),
       _trustStore = trustStore ?? PluginTrustStore.instance,
       _alertsOverride = alertsClient;

  /// [storeTrustToken] הוא אסימון החנות לגרסה שהורדה (עדכון מהחנות); הוא
  /// נשמר רק אם יעיד על הארכיון שהותקן בפועל.
  Future<PreparedInstall> prepareInstall(
    String archivePath, {
    bool forceOverwrite = false,
    String? storeTrustToken,
  }) => NativeIncidentContext.track(
    IncidentActivity.pluginInstall,
    () => _prepareInstall(
      archivePath,
      forceOverwrite: forceOverwrite,
      storeTrustToken: storeTrustToken,
    ),
  );

  Future<PreparedInstall> _prepareInstall(
    String archivePath, {
    required bool forceOverwrite,
    String? storeTrustToken,
  }) async {
    final tempDir = await Directory.systemTemp.createTemp('otz_plugin_');
    try {
      // 1. Extract zip to temp on a worker isolate to avoid blocking the UI.
      final archiveSha256 = await Isolate.run(
        () => extractPluginArchiveSnapshot(archivePath, tempDir.path),
      );

      // 2. Read manifest
      final manifestFile = File(p.join(tempDir.path, 'manifest.json'));
      if (!await manifestFile.exists()) {
        throw Exception('manifest.json לא נמצא בחבילת התוסף');
      }

      final manifestJson = Map<String, dynamic>.from(
        jsonDecode(await manifestFile.readAsString()) as Map,
      );
      final manifest = PluginManifest.fromJson(manifestJson);

      bool isOverwrite = false;
      final existingPlugin = await _repository.getPlugin(manifest.id);
      if (existingPlugin != null) {
        final diff = PluginVersionUtils.compareCoreVersions(
          manifest.version,
          existingPlugin.version,
        );
        if (diff < 0) {
          throw PluginNewerVersionInstalledException(
            manifest.name,
            manifest.version,
            existingPlugin.version,
            pluginId: manifest.id,
          );
        } else if (diff == 0 && !forceOverwrite) {
          throw PluginOverwriteException(manifest.name, manifest.version);
        }
        isOverwrite = true;
      }

      final packageInfo = await PackageInfo.fromPlatform();
      final appVersionErrors = PluginManifestValidator.appVersionErrors(
        manifest,
        appReleaseVersion(packageInfo),
      );
      if (appVersionErrors.isNotEmpty) {
        throw PluginIncompatibleAppVersionException(
          appVersionErrors.join('\n'),
        );
      }
      await PluginManifestValidator.validateManifest(
        manifest: manifest,
        directoryPath: tempDir.path,
        currentAppVersion: appReleaseVersion(packageInfo),
      );
      final extendedReport = await Isolate.run(
        () => PluginExtendedValidator.validate(
          manifest: manifest,
          manifestJson: manifestJson,
          directoryPath: tempDir.path,
        ),
      );
      if (extendedReport.hasErrors) {
        throw Exception(extendedReport.errors.join('\n'));
      }

      final previousGrants = existingPlugin == null
          ? const <String, bool>{}
          : await _grantsFor(existingPlugin);

      // כל התקנה מקומית עוברת כאן (קישור install-local, בורר, גרירה, תוספים
      // מצורפים); האסימון נבדק ונשמר רק בסיום התקנה מוצלחת.
      _pendingArtifacts[tempDir.path] = (
        sha256: archiveSha256,
        sidecarToken: await PluginTrustToken.readSidecar(archivePath),
        storeToken: storeTrustToken,
      );
      return PreparedInstall(
        manifest,
        tempDir.path,
        isOverwrite,
        previousVersion: existingPlugin?.version,
        previousGrantedPermissions: previousGrants,
        archiveSha256: archiveSha256,
      );
    } catch (e) {
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
      rethrow;
    }
  }

  Future<void> finalizeInstall(
    String tempDirPath,
    PluginManifest manifest, {
    required Map<String, bool> grantedPermissions,
    InstalledPlugin? expectedPlugin,
    Map<String, bool> expectedPermissions = const {},
  }) => PluginInstallationLock.run(
    manifest.id,
    () => _finalizeInstall(
      tempDirPath,
      manifest,
      grantedPermissions: grantedPermissions,
      expectedPlugin: expectedPlugin,
      expectedPermissions: expectedPermissions,
    ),
  );

  /// מתקין חבילה רק כאשר המזהה פנוי ואין עבורו נתונים שמורים.
  Future<void> finalizeNewInstall(
    String tempDirPath,
    PluginManifest manifest, {
    required Map<String, bool> grantedPermissions,
  }) => PluginInstallationLock.run(
    manifest.id,
    () => _finalizeInstall(
      tempDirPath,
      manifest,
      grantedPermissions: grantedPermissions,
      requireNewInstallation: true,
    ),
  );

  Future<void> _finalizeInstall(
    String tempDirPath,
    PluginManifest manifest, {
    required Map<String, bool> grantedPermissions,
    InstalledPlugin? expectedPlugin,
    Map<String, bool> expectedPermissions = const {},
    bool requireNewInstallation = false,
  }) => NativeIncidentContext.track(IncidentActivity.pluginInstall, () async {
    final tempDir = Directory(tempDirPath);
    final pending = _pendingArtifacts.remove(tempDirPath);
    Directory? stagedInstallDir;
    var installCommitted = false;
    try {
      _checkPermissionDecisions(manifest, grantedPermissions);
      await resumeRemovalOf(manifest.id);

      final canonicalPath = await AppPaths.getPluginInstallPath(manifest.id);
      final installParent = Directory(p.dirname(canonicalPath));
      await installParent.create(recursive: true);
      stagedInstallDir = await installParent.createTemp('.release-');
      await _copyDirectory(tempDir, stagedInstallDir);
      // אחרי ההעתקה, כדי שהשבתה או הצמדה בזמנה לא יידרסו.
      final existingPlugin =
          expectedPlugin ?? await _repository.getPlugin(manifest.id);

      // עדכון שומר את הסדר הידני; תוסף חדש מצטרף לסוף הסדר הידני, אחרת היה
      // נכנס לפני הבלוק המסודר (raw 900 < 1000+).
      final newUserOrder = existingPlugin != null
          ? existingPlugin.userOrder
          : await _repository.getNextUserOrderForNewPlugin();

      final plugin = _newInstalledPlugin(
        manifest,
        existingPlugin,
        installPath: stagedInstallDir.path,
        userOrder: newUserOrder,
      );

      await _savePluginRecord(
        manifest,
        plugin,
        grantedPermissions,
        expectedPlugin: expectedPlugin,
        expectedPermissions: expectedPermissions,
        requireNewInstallation: requireNewInstallation,
      );
      installCommitted = true;
      if (pending == null) {
        await _trustStore.forget(manifest.id);
      } else {
        await _trustStore.recordInstall(
          manifest.id,
          PluginArtifact(version: manifest.version, sha256: pending.sha256),
          installPath: plugin.installPath,
          sidecarToken: pending.sidecarToken,
          storeToken: pending.storeToken,
        );
      }

      await _deleteReplacedRelease(
        existingPlugin,
        canonicalPath: canonicalPath,
        stagedInstallDir: stagedInstallDir,
      );

      // אם התוסף היה ב-quarantine (קרס בטעינה קודמת), שדרוג מוצלח מוריד אותו.
      await PluginCrashGuard.retry(manifest.id);
    } finally {
      if (!installCommitted &&
          stagedInstallDir != null &&
          await stagedInstallDir.exists()) {
        await stagedInstallDir.delete(recursive: true);
      }
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    }
  });

  void _checkPermissionDecisions(
    PluginManifest manifest,
    Map<String, bool> grantedPermissions,
  ) {
    // הרשאות הבסיס אינן החלטות משתמש — ההשוואה מול הרשימה האפקטיבית.
    final requestedPermissions = effectiveManifestPermissions(
      manifest.permissions,
    ).toSet();
    if (grantedPermissions.keys
            .toSet()
            .difference(requestedPermissions)
            .isNotEmpty ||
        requestedPermissions
            .difference(grantedPermissions.keys.toSet())
            .isNotEmpty) {
      throw ArgumentError(
        'Permission decisions must exactly match manifest permissions',
      );
    }
  }

  InstalledPlugin _newInstalledPlugin(
    PluginManifest manifest,
    InstalledPlugin? existingPlugin, {
    required String installPath,
    required int? userOrder,
  }) {
    return InstalledPlugin(
      pluginId: manifest.id,
      name: manifest.name,
      version: manifest.version,
      installPath: installPath,
      entrypointPath: manifest.entrypoint,
      iconPath: manifest.icon,
      enabled: existingPlugin?.enabled ?? true,
      pinned: existingPlugin?.pinned ?? manifest.defaultPinned,
      pinnedToNavRail: existingPlugin?.pinnedToNavRail ?? false,
      showInTools: existingPlugin?.showInTools ?? true,
      manifest: manifest,
      installedAt: existingPlugin?.installedAt ?? DateTime.now(),
      windowsStorageOrigin:
          existingPlugin?.resolvedWindowsStorageOrigin ??
          PluginWindowsStorageOrigin.isolated,
      linuxIsolatedStorage:
          existingPlugin?.linuxIsolatedStorage ??
          (defaultTargetPlatform == TargetPlatform.linux),
      updatedAt: DateTime.now(),
      userOrder: userOrder,
    );
  }

  Future<void> _savePluginRecord(
    PluginManifest manifest,
    InstalledPlugin plugin,
    Map<String, bool> grantedPermissions, {
    required InstalledPlugin? expectedPlugin,
    required Map<String, bool> expectedPermissions,
    required bool requireNewInstallation,
  }) async {
    if (requireNewInstallation) {
      if (await Directory(
            await AppPaths.getPluginDataPath(manifest.id),
          ).exists() ||
          await Directory(
            await AppPaths.getPluginCachePath(manifest.id),
          ).exists()) {
        throw const PluginInstallIdentityInUse();
      }
      await _repository.createPluginWithPermissions(
        plugin,
        Map.unmodifiable(grantedPermissions),
      );
    } else if (expectedPlugin == null) {
      await _repository.savePluginWithPermissions(
        plugin,
        Map.unmodifiable(grantedPermissions),
      );
    } else {
      await _repository.upgradePluginWithPermissions(
        plugin,
        Map.unmodifiable(grantedPermissions),
        expectedPlugin,
        expectedPermissions,
      );
    }
  }

  Future<void> _deleteReplacedRelease(
    InstalledPlugin? existingPlugin, {
    required String canonicalPath,
    required Directory stagedInstallDir,
  }) async {
    final pluginInstallRoot = p.dirname(canonicalPath);
    final oldInstallDir = existingPlugin == null || existingPlugin.isDevelopment
        ? null
        : Directory(existingPlugin.installPath);
    if (oldInstallDir != null &&
        p.isWithin(pluginInstallRoot, oldInstallDir.path) &&
        !p.isWithin(oldInstallDir.path, stagedInstallDir.path) &&
        oldInstallDir.path != stagedInstallDir.path &&
        await oldInstallDir.exists()) {
      try {
        await oldInstallDir.delete(recursive: true);
      } catch (error) {
        debugPrint('Failed to remove previous plugin release: $error');
      }
    }
  }

  /// החלטות ההרשאה השמורות של תוסף מותקן, מסוננות למניפסט שלו.
  Future<Map<String, bool>> _grantsFor(InstalledPlugin plugin) async {
    final grants = await _repository.getPluginPermissions(plugin.pluginId);
    return {
      for (final grant in grants)
        if (plugin.manifest.permissions.contains(grant.permission))
          grant.permission: grant.granted,
    };
  }

  Future<void> cancelInstall(String tempDirPath) async {
    _pendingArtifacts.remove(tempDirPath);
    final tempDir = Directory(tempDirPath);
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  }

  Future<void> _copyDirectory(Directory source, Directory destination) async {
    await for (var entity in source.list(recursive: false)) {
      if (entity is Directory) {
        var newDirectory = Directory(
          p.join(destination.path, p.basename(entity.path)),
        );
        await newDirectory.create(recursive: true);
        await _copyDirectory(entity.absolute, newDirectory);
      } else if (entity is File) {
        await entity.copy(p.join(destination.path, p.basename(entity.path)));
      }
    }
  }

  /// מסיר את התוסף. `false`, ודבר לא נמחק או בוטל, אם אינו מותקן, אם ההתקנה,
  /// ההפעלה או הרשאת הרקע השתנו מאז ש-[approved] נקרא, או אם [isStillApproved]
  /// חזר בו ברגע המחיקה.
  ///
  /// כל מה שאי אפשר להחזיר נעשה רק אחרי שהרשומה נמחקה: [onRemoved], ואז
  /// ההתראות, הנתונים והקבצים. [PluginRemovalUnfinished] אומר שהתוסף הוסר,
  /// ומה שנכשל אחר כך יושלם ב-[resumeRemovals].
  Future<bool> uninstallPlugin(
    String pluginId, {
    InstalledPlugin? approved,
    bool Function()? isStillApproved,
    bool deleteCorrectionDrafts = false,
    void Function()? onRemoved,
  }) async {
    final plugin = approved ?? await _repository.getPlugin(pluginId);
    if (plugin == null ||
        !await _repository.deletePlugin(
          plugin,
          isStillApproved: isStillApproved,
          deleteCorrectionDrafts: deleteCorrectionDrafts,
        )) {
      return false;
    }
    onRemoved?.call();
    await finishRemoval((
      pluginId: pluginId,
      installPath: plugin.installPath,
      deleteCorrectionDrafts: deleteCorrectionDrafts,
    ));
    return true;
  }

  /// משלים הסרות שהתוכנה נסגרה, או ששלב בהן נכשל, לפני סופן.
  Future<void> resumeRemovals() async {
    for (final removal in await _repository.getPendingRemovals()) {
      try {
        await PluginInstallationLock.run(
          removal.pluginId,
          () => resumeRemovalOf(removal.pluginId),
        );
      } catch (error) {
        debugPrint('Removal of ${removal.pluginId} is still pending: $error');
      }
    }
  }

  /// לפני התקנה או שחזור של אותו מזהה, ומתוך [PluginInstallationLock].
  Future<void> resumeRemovalOf(String pluginId) async {
    for (final removal in await _repository.getPendingRemovals()) {
      if (removal.pluginId == pluginId) await finishRemoval(removal);
    }
  }

  /// שלב שנכשל, כמו קובץ נעול, אינו עוצר את האחרים.
  @visibleForTesting
  Future<void> finishRemoval(PluginRemoval removal) async {
    final pluginId = removal.pluginId;
    Object? failure;
    for (final step in <Future<void> Function()>[
      () => _alerts.cancelPluginNotifications(pluginId),
      if (removal.deleteCorrectionDrafts)
        () => PluginCorrectionSessionService.instance.purgeOwner(pluginId),
      () => _repository.deleteRemovedPluginData(pluginId),
      () => _trustStore.forget(pluginId),
      () => _deletePluginDataDirs(pluginId),
      () => _deleteDirIfExists(removal.installPath),
    ]) {
      try {
        await step();
      } catch (error, stackTrace) {
        debugPrint('Removal step of $pluginId failed: $error\n$stackTrace');
        failure ??= error;
      }
    }
    if (failure != null) throw PluginRemovalUnfinished(failure);
    await _repository.finishRemoval(pluginId);
  }

  /// מאפס את התוסף למצב שלאחר התקנה: מוחק את הנתונים שאגר במסד ואת תיקיות
  /// ה-data וה-cache שלו. קבצי התוסף עצמו, ההרשאות והגדרות התצוגה נשארים.
  Future<void> resetPluginData(String pluginId) async {
    await _repository.clearPluginData(pluginId);
    await _deletePluginDataDirs(pluginId);
  }

  Future<void> _deletePluginDataDirs(String pluginId) async {
    final dataPath = await AppPaths.getPluginDataPath(pluginId);
    final cachePath = await AppPaths.getPluginCachePath(pluginId);
    final obsoleteDirs = <Directory>[];
    final prefix = '.delete-$pluginId-';
    // תיקייה שנותקה, והתוכנה נסגרה לפני שמחיקתה הסתיימה.
    for (final path in [dataPath, cachePath]) {
      final parent = Directory(p.dirname(path));
      if (!await parent.exists()) continue;
      await for (final entry in parent.list()) {
        if (p.basename(entry.path).startsWith(prefix)) {
          await _deleteDirIfExists(entry.path);
        }
      }
    }
    try {
      // מנתקים בלי await כדי שכתיבות חדשות לא ייכנסו למחיקה המתמשכת.
      for (final path in [dataPath, cachePath]) {
        final dir = Directory(path);
        if (!dir.existsSync()) continue;
        final obsolete = dir.parent.createTempSync(prefix);
        obsoleteDirs.add(obsolete);
        dir.renameSync(p.join(obsolete.path, 'contents'));
      }
    } finally {
      await Future.wait(obsoleteDirs.map(_deleteDir));
    }
  }

  // מחיקה סינכרונית של אלפי קבצים תוקעת את ה-UI; האסינכרונית רצה ב-IO pool.
  Future<void> _deleteDirIfExists(String path) async {
    final dir = Directory(path);
    if (await dir.exists()) await _deleteDir(dir);
  }

  Future<void> _deleteDir(Directory dir) async {
    try {
      await dir.delete(recursive: true);
    } on PathNotFoundException {
      // כבר נמחקה, למשל בהשלמה של אותה הסרה.
    }
  }
}
